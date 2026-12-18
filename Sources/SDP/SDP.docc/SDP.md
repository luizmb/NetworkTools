# ``SDP``

SDP session descriptions (RFC 4566), as used in RTSP `ANNOUNCE` bodies. Pure; every platform.

## Overview

A ``SessionDescription`` keeps the lines every description has (`v=`, `o=`, `s=`) as typed
fields, and the session's other lines and each media section's lines in order as ``SDPField``s.
Lines of a type the model doesn't know stay as ``SDPField/other(type:value:)``, so decoding and
encoding give back the same lines.

```swift
let description = SDPCodec.decoder.run(body)      // Result<SessionDescription, SDPDecodingError>
let audio = try description.get().media.first
audio?.attributes.value(of: "rtpmap")             // "96 AppleLossless"
SDPCodec.encoder.run(description)                 // CRLF line ends
```

The decoder accepts CRLF or bare LF line ends and skips empty lines. It checks the syntax of the
lines it models (`o=`, `m=`, `c=`, `b=`, `t=`) and reports problems with their line number. The
encoder writes lines in the order the model holds them, which is the caller's to keep valid
(RFC 4566 §5 gives the order).

## Topics

### Description

- ``SessionDescription``
- ``SDPOrigin``
- ``SDPMedia``
- ``SDPField``

### Field values

- ``SDPConnection``
- ``SDPBandwidth``
- ``SDPTiming``
- ``SDPAttribute``

### Codec

- ``SDPCodec``
- ``SDPDecodingError``
