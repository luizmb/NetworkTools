# ``SSE``

Server-Sent Events (WHATWG HTML §9.2), as a pure codec. Every platform.

## Overview

A stream carries ``SSEMessage`` values: events, comments and the reconnection time.
``SSECodec/encoder`` writes one message; ``SSECodec/feed(_:)`` reads a stream chunk by chunk as
a `Stateful` step, so messages split across reads come out once they're complete.

```swift
import SSE

SSECodec.encoder.run(.event(ServerSentEvent(event: "update", data: "a\nb", id: "7")))
// .success("event: update\nid: 7\ndata: a\ndata: b\n\n")

let (messages, state) = SSECodec.feed(chunk).runStateful(previous)
state.lastEventID   // for a reconnect's Last-Event-ID header
```

`NetworkServer` serves a `Publisher<SSEMessage, Never>` with `Response.eventStream(_:headers:)`.

## Topics

### Messages

- ``SSEMessage``
- ``ServerSentEvent``

### Codec

- ``SSECodec``
- ``SSEDecoderState``
- ``SSEEncodingError``
