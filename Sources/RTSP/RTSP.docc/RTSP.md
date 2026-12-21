# ``RTSP``

An RTSP (RFC 2326) client: a pure message codec and session machine, run over any `TCPTransport`.
Every platform; connections need a backend such as `TCPNIO`.

## Overview

Messages are plain data (``RTSPRequest``, ``RTSPResponse``), and ``RTSPCodec`` holds the
`Convert` values that read and write them. Methods and URIs are open, so AirPlay's own requests
(`POST /pair-setup`, `GET /info`, `FLUSH`…) are ordinary requests. `Content-Length` is never
among a message's headers: the encoder writes it from the body, and the decoder drops it. The
start line (``RTSPStartLine``, also HTTP's request and status lines) is described once, for both
directions, by ``RTSPCodec/startLine``.

A session is a stream transducer, like `MQTTClient`: requests go in as a publisher, events come
out.

```swift
let world = RTSPWorld(transport: TCPTransport.nio.run(TCPNIOWorld(group: group)))
let events = RTSPClient.session(
    to: TCPEndpoint(host: "10.0.1.164", port: 7_000),
    headers: ["User-Agent": "AirPlay/680.6"],
    requests: requests
).run(world)          // Publisher<RTSPClientEvent, RTSPClientError>
```

- **Numbering and headers:** each request gets the next `CSeq` and the session's persistent
  headers: those given to `session`, and the `Session` id once a response carries one.
- **Matching:** responses are matched to requests by `CSeq`, so requests may be pipelined. Each
  comes back as ``RTSPClientEvent/response(_:to:)``. A request the server sends, or a response
  that matches nothing, is reported rather than ending the session.
- **Ending:** the session finishes, closing the connection, once `requests` has finished and every
  response has arrived. It fails if the connection fails, if the server sends bytes that aren't
  RTSP, or if the server closes with responses outstanding.

The protocol is ``RTSPClientMachine/step(_:)``, a pure `Stateful` step that can be tested without
a network; ``RTSPClient`` only connects it.

A session can run its bytes through a `ByteStreamLayer`, and
``RTSPClient/session(to:headers:layer:control:actions:)`` also lets the application steer that layer:
its actions are ``RTSPClientAction``s, requests and layer actions in one ordered stream, so a switch
to encryption lands exactly between the requests around it. Send the switch only once the response
to the request before it has arrived.

## Topics

### Session

- ``RTSPClient``
- ``RTSPWorld``
- ``RTSPClientEvent``
- ``RTSPClientError``
- ``RTSPClientAction``

### Protocol

- ``RTSPClientMachine``
- ``RTSPClientState``
- ``RTSPClientInput``
- ``RTSPClientCommand``

### Messages

- ``RTSPRequest``
- ``RTSPResponse``
- ``RTSPMessage``
- ``RTSPMethod``
- ``RTSPHeaders``
- ``RTSPHeader``

### Codec

- ``RTSPCodec``
- ``RTSPStartLine``
- ``RTSPDecodingError``
- ``RTSPEncodingError``
