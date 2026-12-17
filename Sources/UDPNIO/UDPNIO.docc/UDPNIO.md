# ``UDPNIO``

A `UDPTransport` over SwiftNIO: unicast, broadcast and multicast. Apple platforms, Linux and Android.

## Overview

The transport is a `Reader` over ``UDPNIOWorld``, the event loop group, which the application owns
and supplies at its boundary:

```swift
let world = UDPNIOWorld(group: MultiThreadedEventLoopGroup(numberOfThreads: 1))
let transport = UDPTransport.nio.runReader(world)
```

Binding sets `SO_REUSEADDR` (and `SO_REUSEPORT`) when asked, so several processes can share a port
such as mDNS's 5353. For multicast it joins each group and sets the multicast TTL and loopback.
Received datagrams are buffered from the moment the channel is active. Cancelling `receive`, or
calling `close`, closes the channel.

## Topics

- ``UDPNIOWorld``
