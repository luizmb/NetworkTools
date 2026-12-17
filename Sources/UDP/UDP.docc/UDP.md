# ``UDP``

A protocol-neutral UDP datagram transport, described as values. Every platform.

## Overview

Protocols that run over UDP are written against ``UDPTransport`` and stay free of a socket library;
a backend such as `UDPNIO` supplies the real socket at the application's boundary.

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
datagrams as a `receive` publisher, and `send` and `close` as publishers too.
``UDPTransport/unavailable`` fails every bind, for platforms or tests without sockets.

## Topics

### Transport

- ``UDPTransport``
- ``UDPSocket``
- ``UDPBinding``
- ``UDPMulticast``

### Datagrams

- ``Datagram``
- ``UDPEndpoint``

### Errors

- ``UDPError``
