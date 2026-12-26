# ``PTPIP``

ISO 15740 Picture Transfer Protocol over IP (CIPA DC-005): the protocol cameras speak over Wi-Fi
and USB tethering. Packet and dataset codecs, the session as a pure state machine, and a runtime
over any `TCPTransport`. Every platform.

## Overview

Not to be confused with the `PTP` target, which is IEEE 1588 time sync.

- **Packets and datasets** are plain data (``PTPIPPacket``, ``PTPIPDeviceInfo``,
  ``PTPIPObjectInfo``). ``PTPIPCodec`` holds the `Convert` values that read and write them, and
  ``PTPIPCodec/frames(_:)`` splits a TCP byte stream into packets.
- **Codes are open:** ``PTPIPOperationCode``, ``PTPIPResponseCode``, ``PTPIPEventCode`` and
  ``PTPIPObjectFormat`` are structs with the standard's values as constants, so a vendor's codes
  are just more constants and an unknown code keeps its value.
- **The session** is ``PTPIPSessionMachine``, a pure `Stateful` step: the handshake on the
  command and event channels, transaction numbering (`OpenSession` is transaction 0), one
  operation at a time, data phases in both directions, and keep-alive probes.
- **Drivers** put a protocol on top: a ``PTPIPDriver`` is another pure step that turns the
  caller's commands and the session's events into operations and outputs. The session folds it
  into the same state, so an event can queue the next operation without any feedback channel.
  A vendor's protocol, in the app that needs it, is a driver.

```swift
let world = PTPIPWorld(transport: TCPTransport.nio.run(tcpWorld), entropy: entropy)

PTPIPIdentity.generate(name: "PhotoCulling")      // a GUID drawn from the world's random numbers
    .run(world)                             // Publisher<PTPIPIdentity, Never>

PTPIP.session(to: camera, identity: identity, operations: .sequence([
    PTPIPOperation(code: .openSession, parameters: [1]),
    PTPIPOperation(code: .getDeviceInfo),
]))
.run(world)                                 // Publisher<PTPIPSessionEvent, PTPIPError>
```

## Topics

### Session

- ``PTPIPSessionMachine``
- ``PTPIPSessionState``
- ``PTPIPSessionEvent``
- ``PTPIPOperation``
- ``PTPIPOperationResult``
- ``PTPIPError``
- ``PTPIPWorld``

### Drivers

- ``PTPIPDriver``
- ``PTPIPDrivenMachine``

### Wire format

- ``PTPIPCodec``
- ``PTPIPPacket``
- ``PTPIPDeviceInfo``
- ``PTPIPObjectInfo``
