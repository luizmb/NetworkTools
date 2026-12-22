# ``UDP``

A protocol-neutral UDP datagram transport, described as values. Every platform.

## Overview

Protocols that run over UDP are written against ``UDPTransport`` and stay free of a socket library;
a backend supplies the real socket at the application's boundary: `UDPNIO` (SwiftNIO) or `UDPPosix`
(plain POSIX sockets, with kernel receive timestamps).

```swift
let binding = UDPBinding(
    host: "0.0.0.0",
    port: 5_353,
    reuseAddress: true,
    broadcast: false,
    multicast: UDPMulticast(groups: ["224.0.0.251"], ttl: 255, loopback: true)
)

transport.bind(binding) // Publisher<UDPSocket, UDPError>
```

Binding is cold: nothing opens until the publisher is subscribed. A ``UDPSocket`` exposes its
datagrams as a `receive` publisher, and `send` and `close` as publishers too. ``UDPSocket/sendAll``
sends a batch in order with one flush, for bursts such as a paced audio stream; a socket built
without one sends the batch a datagram at a time.
``UDPTransport/unavailable`` fails every bind, for platforms or tests without sockets.

A received ``Datagram`` says when it arrived in ``Datagram/receivedAt``: a
``DatagramTimestamp/kernel(sinceEpoch:)`` time when the backend reads the kernel's timestamp, or a
``DatagramTimestamp/clock(_:)`` reading of the backend's injected clock. Each socket keeps at most
``UDPSocket/bufferLimit`` unread datagrams, dropping the oldest.

## Topics

### Transport

- ``UDPTransport``
- ``UDPSocket``
- ``UDPBinding``
- ``UDPMulticast``

### Datagrams

- ``Datagram``
- ``DatagramTimestamp``
- ``UDPEndpoint``

### Errors

- ``UDPError``
