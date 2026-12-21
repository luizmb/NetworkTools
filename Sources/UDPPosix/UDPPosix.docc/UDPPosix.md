# ``UDPPosix``

A `UDPTransport` over plain POSIX sockets, with kernel receive timestamps. Apple platforms, Linux
and Android.

## Overview

Every received `Datagram` carries `receivedAt: .kernel(sinceEpoch:)`, the wall-clock time the
kernel took as the datagram arrived: `SO_TIMESTAMPNS` (nanoseconds) on Linux and Android,
`SO_TIMESTAMP` (microseconds) on Apple platforms. That is the arrival time a protocol like PTP
needs on its event port. `UDPNIO` can't offer it, because SwiftNIO doesn't pass the kernel's
timestamp on, so its datagrams are stamped from a clock when they reach the channel instead.

The transport is a `Reader` over ``UDPPosixWorld``, which the application supplies at its boundary:

```swift
let world = UDPPosixWorld(queue: DispatchQueue(label: "udp"), clock: ContinuousClock().eraseToAnyClock())
let transport = UDPTransport.posix.run(world)
```

- **`queue`:** where reads are handled. A dispatch source wakes on it when datagrams are waiting,
  so no thread blocks; the application owns the queue.
- **`clock`:** stamps a datagram the kernel gave no timestamp for (`.clock(_)`), which the
  supported systems don't do in practice.

Binding sets `SO_REUSEADDR` (and `SO_REUSEPORT`) when asked, and `SO_BROADCAST`. For multicast it
sets the TTL (hop limit) and loopback for the socket's address family and joins each group on
`UDPMulticast.interface` (IPv4 groups; it is also where IPv4 multicast is sent from), or on the
default interface when that is `nil`. Received datagrams are buffered from the moment the socket is bound, keeping the
newest `UDPSocket.bufferLimit`. Cancelling `receive`, or calling `close`, closes the socket.

Binding ports below 1024, such as PTP's 319 and 320, needs root or, on Linux, the
`CAP_NET_BIND_SERVICE` capability (`sudo setcap 'cap_net_bind_service=+ep' <executable>`).

## Topics

- ``UDPPosixWorld``
