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

## Topics

- ``TCPTransport``
- ``TCPConnection``
- ``TCPEndpoint``
- ``TCPError``
