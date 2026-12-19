# ``RTP``

RTP data packets and RTCP control packets (RFC 3550): pure codecs, a sender state machine,
wrap-aware sequence comparison, length-prefixed framing for stream transports (RFC 4571), and a UDP
sender.
Every platform; sending needs a `UDPTransport`.

## Overview

Everything but ``RTPSession`` is pure: no sockets, no clocks. Profile-specific packets (such as
AirPlay's control and sync packets) belong to the protocol built on top.

### Packets

``RTPPacket`` stores only what can vary: the version is always 2, and the padding bit, extension
bit and CSRC count follow from ``RTPPacket/paddingLength``, ``RTPPacket/headerExtension`` and
``RTPPacket/csrcs``. The packet is plain data: ``RTPCodec/decoder`` and ``RTPCodec/encoder`` are the
`Convert` values that know its bytes, and the first two octets go through ``RTPCodec/headerBits``.

```swift
let packet = RTPPacket(payloadType: 96, sequenceNumber: 1, timestamp: 352, ssrc: 0x1234_5678, payload: audio)

RTPCodec.encoder.run(packet)  // Result<[UInt8], RTPEncodingError>
RTPCodec.decoder.run(bytes)   // Result<RTPPacket, RTPDecodingError>
packet.with(marker: true)
RTPPacket.lens.payload   // Lens<RTPPacket, [UInt8]>
```

Decoding fails with ``RTPDecodingError``: a truncated header, CSRC list or extension, a version
other than 2, or a padding count of zero or longer than the packet. Encoding fails with
``RTPEncodingError`` when a field doesn't fit its wire width.

### Sending

``RTPSender/next(_:frames:marker:)`` is a `Stateful<RTPSenderState, RTPPacket>`: it builds the next
packet, then moves the sequence number on by one and the timestamp by the frames the payload covers,
both wrapping around. The random start RFC 3550 asks for is a `Gen`, run against the generator the
application supplies:

```swift
var rng = SystemRandomNumberGenerator()
let start = RTPSenderState.random(payloadType: 96).run(&rng)

let (packet, next) = RTPSender.next(frame, frames: 352).runStateful(start)
```

### Sending over UDP

``RTPSession/send(_:to:binding:start:pacing:)`` runs the sender over the transport and clock of an
``RTPWorld``, supplied through `Reader`. Each ``RTPMedia`` chunk becomes the next packet. With
``RTPPacing`` each packet waits for its media time (the frames before it at the clock rate);
without, packets go out as fast as the media arrives. A packet that fails to encode or send comes
out as an ``RTPSendDiagnostic`` and the stream goes on; ``RTPSendError`` is kept for the socket.
The socket opens on subscription and closes when the media ends or the subscription is cancelled.

```swift
let world = RTPWorld(transport: UDPTransport.nio.runReader(udp), clock: ContinuousClock().eraseToAnyClock())

RTPSession.send(media, to: UDPEndpoint(host: "192.168.1.20", port: 6_000), binding: anyPort, start: start, pacing: RTPPacing(clockRate: 44_100))
    .runReader(world) // Publisher<Either<RTPSendDiagnostic, RTPPacket>, RTPSendError>
```

### RTCP

``RTCPCodec`` decodes and encodes compound datagrams of ``RTCPPacket``s (``RTCPCodec/decoder``,
``RTCPCodec/encoder``; single packets with ``RTCPCodec/packetDecoder`` and
``RTCPCodec/packetEncoder``): sender reports
(``RTCPSenderReport``), receiver reports (``RTCPReceiverReport``) with their ``RTCPReportBlock``s,
source descriptions, BYE and APP. Other packet types (such as RFC 4585 feedback) are kept as
``RTCPUnknownPacket``. Padding is removed when decoding and never written.

A sender counts what it sends with ``RTCPSenderStatistics/count(_:)``, a `Stateful` step, and builds
its report with ``RTCPSenderStatistics/senderReport(ssrc:at:rtpTimestamp:reports:)``. The caller
reads the wall clock; ``NTPTimestamp/since1970(_:)`` only converts. RFC 3550's adaptive report
interval (§6.3) is not implemented: send reports at the interval the profile asks for (5 s is the
usual minimum).

A receiver keeps one ``RTCPReceiverStatistics`` per source. ``RTCPReceiverStatistics/received(_:arrival:)``
tracks sequence numbers (probation for new sources, wraparound, restarts) and jitter, following RFC 3550's
appendices A.1 and A.8; ``RTCPReceiverStatistics/senderReport(_:arrival:)`` notes each sender report; and
``RTCPReceiverStatistics/reportBlock(ssrc:at:)`` makes the ``RTCPReportBlock`` (fraction lost since the
last block, cumulative loss, highest sequence number, jitter, LSR and DLSR). Arrival times come from the
caller, in media-clock ticks for packets (``RTCPReceiverStatistics/mediaTime(_:clockRate:)`` converts).

```swift
let report = statistics.senderReport(ssrc: ssrc, at: .since1970(wallClock), rtpTimestamp: mediaTime)
RTCPCodec.encoder.run([.senderReport(report), .sourceDescription([RTCPSourceDescription(source: ssrc, items: [.text(RTCPSourceDescriptionItem.cname, "pi@studio")])])])
```

### Receiving

``RTPSerial`` compares sequence numbers and timestamps the short way round the circle, so 0 comes
after 65535.

### Stream framing

On TCP, each packet follows a 16-bit big-endian length. ``RTPFraming/rfc4571`` counts the packet
only; ``RTPFraming/inclusiveLength`` counts the two length octets too, as AirPlay 2's buffered audio
does. ``RTPFraming/feed(_:)`` is a `Stateful` over an ``RTPFrameBuffer``: it returns every frame a
chunk completes and keeps the rest for the next chunk.

## Sources

- RFC 3550, *RTP: A Transport Protocol for Real-Time Applications* (§5.1, §5.3.1, §8).
- RFC 4571, *Framing RTP and RTCP Packets over Connection-Oriented Transport*.
- RTCP test fixtures are compound SR + SDES datagrams captured from the same FFmpeg muxer.
- RFC 1982, *Serial Number Arithmetic*.
- AirPlay's inclusive length: shairport-sync, `ap2_buffered_audio_processor.c` (commit 89d589f),
  which subtracts 2 from each frame's length before reading it.
- The test fixture is a stream captured from FFmpeg's RTP muxer.

## Topics

### Packets

- ``RTPPacket``
- ``RTPHeaderExtension``
- ``RTPHeaderBits``

### Codec

- ``RTPCodec``
- ``RTPWire``
- ``RTPWriter``
- ``RTPDecodingError``
- ``RTPEncodingError``
- ``RTPParser``
- ``RTPEncoder``

### Sending and receiving

- ``RTPSender``
- ``RTPSenderState``
- ``RTPSerial``

### Sending over UDP

- ``RTPSession``
- ``RTPWorld``
- ``RTPMedia``
- ``RTPPacing``
- ``RTPSendDiagnostic``
- ``RTPSendError``

### RTCP

- ``RTCPCodec``
- ``RTCPPacket``
- ``RTCPPacketType``
- ``RTCPSenderReport``
- ``RTCPReceiverReport``
- ``RTCPReportBlock``
- ``RTCPSourceDescription``
- ``RTCPSourceDescriptionItem``
- ``RTCPGoodbye``
- ``RTCPApplication``
- ``RTCPUnknownPacket``
- ``RTCPHeaderBits``
- ``RTCPSenderStatistics``
- ``RTCPReceiverStatistics``
- ``NTPTimestamp``
- ``RTCPWire``
- ``RTCPWriter``
- ``RTCPDecodingError``
- ``RTCPEncodingError``
- ``RTCPParser``
- ``RTCPEncoder``

### Stream framing

- ``RTPFraming``
- ``RTPFrameBuffer``
- ``RTPFramingError``
