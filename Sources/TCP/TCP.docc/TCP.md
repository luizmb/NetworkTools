# ``TCP``

A protocol-neutral TCP connection, described as values. Every platform.

## Overview

Protocols that run over TCP are written against ``TCPTransport`` and stay free of a socket
library; a backend such as `TCPNIO` supplies the real connection at the application's boundary.

```swift
transport.connect(TCPEndpoint(host: "10.0.1.164", port: 7_000))   // Publisher<TCPConnection, TCPError>
```

Connecting is cold: nothing opens until the publisher is subscribed. A ``TCPConnection`` exposes
the bytes it receives as a `receive` publisher, and `send` and `close` as publishers too.
``TCPTransport/unavailable`` fails every connect, for platforms or tests without sockets.

A ``ByteStreamLayer`` transforms a connection's bytes each way (framing, encryption) as pure
`Stateful` steps. A protocol that runs its connection through a `scan` keeps the layer's state
next to its own; ``ByteStreamLayer/plain`` leaves the bytes as they are.

``ByteStreamLayer/switchable(_:)`` starts plain and, once `Stateful.switchOn(_:using:)` runs over
its state, sends every later byte through a layer built from keys known only then (AirPlay 2 turns
on encryption this way after pairing). Its state is a ``SwitchableLayerState``.

## Topics

- ``TCPTransport``
- ``TCPConnection``
- ``TCPEndpoint``
- ``TCPError``
- ``ByteStreamLayer``
- ``NoLayerState``
- ``SwitchableLayerState``
