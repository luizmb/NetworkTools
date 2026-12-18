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
(CryptoKit, swift-crypto or another library), so this library depends on no crypto package.

``EncryptedFraming/layer(_:)`` puts both steps together as a `ByteStreamLayer`, whose state
(``EncryptedStreamState``, both counters) is kept by the protocol running the connection, next to
its own. Frames are sealed in the order the protocol writes them, and nothing outside that state
remembers a counter:

```swift
let world = EncryptedStreamWorld(cipher: ChaChaPoly(seal: mySeal, open: myOpen))
let layer = EncryptedFraming.layer(EncryptedStreamKeys(sending: writeKey, receiving: readKey))
    .runReader(world)
    .mapError(\.tcpError)

RTSPClient.session(to: endpoint, layer: layer, requests: requests)
```

## Topics

- ``EncryptedFraming``
- ``ChaChaPoly``
- ``EncryptedStreamKeys``
- ``InboundFrames``
- ``EncryptedStreamWorld``
- ``EncryptedStreamState``
- ``EncryptedStreamError``
- ``AEADError``
