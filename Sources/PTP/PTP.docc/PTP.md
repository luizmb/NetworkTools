# ``PTP``

IEEE 1588 Precision Time Protocol (version 2): the message codec, the time-transmitter and
time-receiver state machines as pure steps, and a session over any `UDPTransport`. Every platform;
sockets need a backend such as `UDPNIO` or `UDPPosix`.

## Overview

AirPlay 2 keeps its speakers in step with PTP: the sender is the time transmitter, and each
speaker follows it.

- **Messages** are plain data (``PTPMessage``), and ``PTPCodec`` holds the `Convert` values that
  read and write them: Sync, Delay_Req, the peer-delay messages, Follow_Up, Delay_Resp, Announce
  and Signaling. TLVs after a body (Apple's Follow_Up carries one) are kept as they are and can
  be read with ``PTPCodec/tlvs``.
- **The protocol** is two pure `Stateful` steps. ``PTPTimeTransmitter`` sends two-step Syncs and
  Announces to its peers on schedule and answers Delay_Req. ``PTPTimeReceiver`` follows the best
  time transmitter it hears (IEEE 1588's dataset comparison, ``PTPBestTimeTransmitter``), pairs
  Syncs with their Follow_Ups, sends Delay_Req and measures the offset. ``PTPMaths`` holds the
  arithmetic.
- **Time** is local time (the injected clock) on one side and PTP time on the other.
  ``PTPMeasurement/offset`` is the difference, and ``PTPClock`` reads PTP time as a `Clock`: the
  local clock plus one measured offset.
- **Naming:** IEEE 1588g-2022 calls the roles *time transmitter* and *time receiver* (formerly
  master and slave); the Announce fields keep the standard's names.

```swift
let world = PTPWorld(transport: UDPTransport.nio.runReader(udpWorld), clock: udpWorld.clock)

// Send time to AirPlay speakers (SETPEERS gives the hosts).
PTPSession.timeTransmitter(PTPTimeTransmitterConfiguration(identity: identity), peers: peers)
    .runReader(world)                  // Publisher<Either<PTPDiagnostic, PTPTimeTransmitterState>, …>

// Follow a time transmitter, as a clock.
PTPSession.clock(PTPTimeReceiverConfiguration(identity: identity))
    .runReader(world)                  // Publisher<PTPClock, PTPSessionError>
```

### Ports and privileges

PTP uses UDP ports 319 (event) and 320 (general). Binding them needs root, or on Linux the
`CAP_NET_BIND_SERVICE` capability (`sudo setcap cap_net_bind_service=+ep ./MyStreamer`).
``PTPNetwork`` can name other ports, for tests or a relay.

### Accuracy

Times are software timestamps on the world's clock. A received message uses the transport's
clock stamp when it has one (`UDPNIO` stamps every datagram), otherwise the clock when the session
reads it. A sent message's time is the local time of the input that caused it, so the session
sends at once. Kernel timestamps (`UDPPosix`) are on the wall clock rather than the session clock,
so they aren't used yet. [nqptp](https://github.com/mikebrady/nqptp), the time follower
shairport-sync uses, is the reference for AirPlay's behaviour.

## Topics

### Session

- ``PTPSession``
- ``PTPWorld``
- ``PTPNetwork``
- ``PTPSessionError``
- ``PTPDiagnostic``
- ``PTPClock``

### Time transmitter

- ``PTPTimeTransmitter``
- ``PTPTimeTransmitterConfiguration``
- ``PTPTimeTransmitterState``
- ``PTPTimeTransmitterInput``

### Time receiver

- ``PTPTimeReceiver``
- ``PTPTimeReceiverConfiguration``
- ``PTPTimeReceiverState``
- ``PTPTimeReceiverInput``
- ``PTPTimeReceiverEvent``
- ``PTPForeignTimeTransmitter``
- ``PTPPendingSync``
- ``PTPPendingDelay``
- ``PTPBestTimeTransmitter``

### Measurement

- ``PTPMaths``
- ``PTPMeasurement``

### Steps

- ``PTPStep``
- ``PTPOutgoing``
- ``PTPPort``

### Messages

- ``PTPMessage``
- ``PTPHeader``
- ``PTPFlags``
- ``PTPBody``
- ``PTPMessageType``
- ``PTPTimestamp``
- ``PTPPortIdentity``
- ``PTPClockQuality``
- ``PTPAnnounce``
- ``PTPTLV``

### Codec

- ``PTPCodec``
- ``PTPWire``
- ``PTPWriter``
- ``PTPParser``
- ``PTPEncoder``
- ``PTPDecodingError``
- ``PTPEncodingError``
- ``Nibbles``
- ``TimestampFields``
