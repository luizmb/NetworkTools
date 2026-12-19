# ``SonyCamera``

Sony cameras over PTP/IP: Sony's vendor codes and operations, capture, download and live view as
a pure driver, and discovery over Bonjour and USB tethering.

## Overview

- **Operations** are values (``SonyOperations``); Sony's codes are constants of the open `PTPIP`
  code types (``SonyOperationCode``, ``SonyDeviceProperty``, ``SonyControl``).
- **The protocol** is a `PTPIPDriver` (``SonyDriverMachine``): a pure `Stateful` step that opens
  the PTP session, runs ``SonyCommand``s, and reports ``SonyEvent``s. Capture-and-download presses
  the shutter, waits for the camera's `objectAdded`, checks the object is a RAW and downloads it,
  all inside the step. Live view fetches one frame per ``SonyCommand/liveViewFrame-swift.enum.case``: merge
  ``SonyCommand/liveViewTicks(every:clock:)`` with an injected clock to stream.
- **Discovery** (Apple, Linux and Android) is ``SonyDiscovery``: Bonjour's `_ptp._tcp`, plus a
  PTP/IP handshake at ``SonyDiscoveryMachine/candidates(for:)`` behind every wired interface that
  appears. The interface list, the clock, the GUID's random numbers and the sockets all come from
  ``SonyDiscoveryWorld``.

```swift
PTPIP.session(
    to: camera.endpoint,
    identity: identity,
    commands: Publisher.sequence([.startLiveView, .captureAndDownload])
        .merge(with: SonyCommand.liveViewTicks(every: .milliseconds(33), clock: clock))
)
.runReader(ptpipWorld)                        // Publisher<SonyEvent, PTPIPError>

SonyDiscovery.discover().runReader(world)     // Publisher<SonyDiscoveryEvent, Never>
```

## Topics

### Session

- ``SonyCommand``
- ``SonyEvent``
- ``SonyCameraError``
- ``SonyDriverMachine``
- ``SonyDriverState``

### Operations and codes

- ``SonyOperations``
- ``SonyOperationCode``
- ``SonyDeviceProperty``
- ``SonyControl``
- ``SonyCodec``

### Discovery

- ``SonyDiscoveryMachine``
- ``SonyDiscoveredCamera``
- ``SonyDiscoveryEvent``
- ``SonyUSBInterface``
