# ``AirPlay``

AirPlay 1 and 2 control packets: sync, anchor, resend and timing. Pure; every platform.

## Overview

AirPlay audio is RTP (see the `RTP` module), but its control and timing ports carry Apple's own
packets. They look like RTP (version 2, a marker bit and a 7-bit type in the second octet) and are
read through `RTPCodec.headerBits`, but they are not RTCP. ``AirPlayControlPacket`` models them as
plain data; ``AirPlayControlCodec/decoder`` and ``AirPlayControlCodec/encoder`` are the `Convert`
values that know their bytes. The encoder can't fail, so `encoder.run(packet).get()` needs no `try`.

| Type | Octet | Version | What it does |
|---|---|---|---|
| ``AirPlaySync`` | `0xD4` | 1 | Ties the RTP timestamp playing now to an NTP time. |
| ``AirPlayAnchor`` | `0xD7` | 2 (realtime) | The same on the sender's PTP clock, which it names. |
| ``AirPlayResendRequest`` | `0xD5` | 1 and 2 | Asks for lost packets again. |
| ``AirPlayResendResponse`` | `0xD6` | 1 and 2 | A resent packet after a 4-octet header. |
| ``AirPlayTiming`` | `0xD2` / `0xD3` | 1 | NTP-style clock request and reply. |

The first sync or anchor after a flush sets the extension bit of the first octet (`0x90`):
``AirPlaySync/isFirst``. The latency the sender asks for is the gap between its two RTP
timestamps (``AirPlaySync/latency``; 77175 frames for AirPlay 2 realtime).

```swift
let sync = AirPlayControlPacket.sync(AirPlaySync(
    isFirst: true,
    rtpTimestampLessLatency: playing &- latency,
    time: .since1970(wallClock),
    rtpTimestamp: playing
))
socket.send(Datagram(remote: control, payload: AirPlayControlCodec.encoder.run(sync).get()))
```

This module only has the packets. The session that uses them (RTSP setup, pairing, encryption,
when to sync, which packets to resend) is still to come.

## Sources

Apple publishes no specification. Layouts follow shairport-sync's `rtp.c` (commit 89d589f), an
AirPlay receiver, which reads what real AirPlay 1 and 2 senders send.

## Topics

### Packets

- ``AirPlayControlPacket``
- ``AirPlayControlType``
- ``AirPlayControlHeader``
- ``AirPlaySync``
- ``AirPlayAnchor``
- ``AirPlayResendRequest``
- ``AirPlayResendResponse``
- ``AirPlayTiming``

### Codec

- ``AirPlayControlCodec``
- ``AirPlayControlWire``
- ``AirPlayControlWriter``
- ``AirPlayControlDecodingError``
- ``AirPlayControlParser``
- ``AirPlayControlEncoder``
