# ``UDPNIO``

A `UDPTransport` over SwiftNIO: unicast, broadcast and multicast. Apple platforms, Linux and Android.

## Overview

The transport is a `Reader` over ``UDPNIOWorld``: the event loop group, which the application owns,
and the clock that stamps received datagrams, both supplied at the application's boundary:

```swift
let world = UDPNIOWorld(group: MultiThreadedEventLoopGroup(numberOfThreads: 1), clock: ContinuousClock().eraseToAnyClock())
let transport = UDPTransport.nio.run(world)
```

Binding sets `SO_REUSEADDR` (and `SO_REUSEPORT`) when asked, so several processes can share a port
such as mDNS's 5353. For multicast it joins each group and sets the multicast TTL and loopback; when
`UDPMulticast.interface` names a local IPv4 address, IPv4 groups are joined, and multicast sent, on
that interface.
Received datagrams are buffered from the moment the channel is active, keeping the newest
`UDPSocket.bufferLimit`, and each carries `receivedAt: .clock(_)`, read from the world's clock as it
reaches the channel. SwiftNIO doesn't pass kernel timestamps on; use `UDPPosix` for those.
Cancelling `receive`, or calling `close`, closes the channel.

## Topics

- ``UDPNIOWorld``
