# ``TCPNIO``

A `TCPTransport` over SwiftNIO. Apple platforms, Linux and Android.

## Overview

The transport is a `Reader` over ``TCPNIOWorld``, the event loop group, which the application owns
and supplies at its boundary:

```swift
let world = TCPNIOWorld(group: MultiThreadedEventLoopGroup(numberOfThreads: 1))
let transport = TCPTransport.nio.runReader(world)
```

Connections set `TCP_NODELAY`, so small request/response messages go out at once. Received bytes
are buffered from the moment the connection is open. Cancelling `receive`, or calling `close`,
closes the connection.

## Topics

- ``TCPNIOWorld``
