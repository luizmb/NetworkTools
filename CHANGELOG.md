# Changelog

All notable changes to this project will be documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.0.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

### Removed
- **Breaking:** the `SonyCamera` module. A vendor's protocol belongs in the app that speaks it, so changes to it don't
  make every other package update. `PTPIP` keeps what a driver needs: `PTPIPDriver`, `PTPLink`, the open code types and
  ImageCaptureCore discovery.

### Changed
- `PTPImageCaptureDiscovery.cameras()` documents that iOS apps need `NSCameraUsageDescription`: without it iOS denies
  control without asking, and no camera is ever found.

## [0.11.0] - 2026-12-23

### Added
- `PTPImageCaptureDiscovery.cameras()` (PTPIP, iOS and macOS): the cameras ImageCaptureCore reaches, usually over USB,
  as a lazy `Publisher` of `.found` / `.lost`. On iOS it asks for control of cameras first. (#94)
- `PTPLink.imageCapture(opening:)`: opens a found camera's session and emits its link. The link's events fail with
  `connectionLost` when the camera closes the session or is unplugged, so a driver session over it ends; closing the
  link closes the camera's session. (#94)
- `PTPLink` (PTPIP): a PTP session over a transport that carries whole operations, and
  `PTPIPDriver.session(over:commands:)` to run any driver over it, `.sony` included. The session is a pure
  `PTPLinkMachine`: one operation at a time, transaction IDs assigned, every result and event fed to the driver.
  Link failures surface as the existing `PTPIPError.connection`. (#89)
- `PTPLink.imageCapture(_:)` (iOS, macOS): a camera through ImageCaptureCore, usually over USB. `OpenSession` and
  `CloseSession` are answered locally, since ImageCaptureCore owns the session. (#89)
- `PTPUSBContainer`: the USB container of PTP (command, response, event, and the data phase's payload). (#89)
- `PTPLink.sony(commands:)` (SonyCamera): the Sony driver over a link. (#89)
- `HTTPServer.serve(host:port:router:webSockets:maximumWebSocketMessageSize:)` (NetworkServer): the server as a lazy,
  cancellable `Publisher<HTTPServerListening, HTTPServerError>`. Subscribing binds and emits the port actually bound,
  so port 0 works; cancelling stops the server. It blocks no thread, unlike `start`. (#88)
- `SonyOperations.handshake` (SonyCamera): the SDIO connect handshake (0x9201 phases 1–3 and the extended device info,
  0x9202), which the driver now runs right after `OpenSession`. Commands wait until it completes. (#92)
- `SonyOperations.allProperties` (0x9209) and `SonyCodec.properties`, decoding every property into `SonyPropertyInfo`:
  type, whether it is writable now, default and current values, and the allowed range or values. (#92)
- `SonyEventCode` (`objectAdded` 0xC201, `propertyChanged` 0xC203), `sonyLiveViewObjectHandle`, and the property
  codes an ILCE-7RM5 reports (`whiteBalance`, `fNumber`, `focusMode`, `exposureBias`, `shutterSpeed`, `iso`, …). (#92)
- Core: `BinaryCodec<A>` (FP's byte `Codec` with `ParseError<Int>`) with `byte`, `integer(_:)` in either byte order,
  `bytes(count:)` and `remaining`; `TextCodec<A>` with `integer(radix:)` and finite `decimal` number syntax. One
  description parses and prints.
- `HTTPRouting`: routes that both match and build requests from one description, as FP `Codec`s over a request's
  method, path segments and query items. An enum of routes comes in through its `@Prisms`; `RouteRequest` converts
  to and from request targets with percent-encoding.
- `RTCPReceiverStatistics`: a receiver's per-source report-block fields as a pure `Stateful` fold, following RFC 3550
  appendices A.1 (sequence tracking with probation, wraparound and restarts), A.3 (expected, lost, fraction lost per
  interval) and A.8 (interarrival jitter), plus LSR and DLSR from sender reports. Arrival times come from the caller.
- `ByteStreamLayer.switchable(_:)` and `Stateful.switchOn(_:using:)` (TCP): a layer that starts plain and switches to
  one built from keys known only later, for AirPlay 2's encryption after `/pair-verify`.
- `RTSPClient.session(to:headers:layer:control:actions:)` with `RTSPClientAction`: requests and layer actions in one
  ordered stream, so a layer switch lands exactly between the requests around it.
- `PTPIP`: ISO 15740 Picture Transfer Protocol over IP (CIPA DC-005), the protocol cameras speak over Wi-Fi and USB.
  `PTPIPCodec` (`Convert` values) reads and writes every packet type and the `DeviceInfo` and `ObjectInfo` datasets,
  and frames a TCP stream into packets. `PTPIPSessionMachine` is a pure `Stateful` session: both channels' handshake,
  transaction numbering, one operation at a time, data phases both ways, probes. `PTPIPDriver` runs a protocol on top
  as another pure step folded into the session's state, so events can queue operations without a feedback channel.
  `PTPIP.session(to:identity:operations:)` and `PTPIPDriver.session(to:identity:commands:)` run it over a
  `TCPTransport`; `PTPIPIdentity.generate(name:)` draws a GUID from the world's random numbers.
- `SonyCamera`: Sony cameras over PTP/IP, ported from PhotoCulling to the house rules (no Combine, actors or classes
  holding state; every effect injected). Sony's codes and operations as values; `PTPIPDriver.sony`, a pure driver for
  device and storage info, object listing, downloads and thumbnails, capture, capture-and-download of the new RAW,
  live view (one frame per `.liveViewFrame`, with `SonyCommand.liveViewTicks(every:clock:)` to stream) and
  properties; `SonyDiscovery.discover()` (Apple, Linux, Android) finds cameras over Bonjour (`_ptp._tcp`) and behind
  USB tethering with a PTP/IP probe, the interface list coming from the world (`SonyUSBInterface.wired`:
  `NWPathMonitor` on Apple, the system device list polled on a clock elsewhere).
- Bonjour advertising on Linux and Android: `Bonjour.listen` listens with a SwiftNIO TCP listener and
  advertises with the MDNS responder, with the host name, addresses and probe-delay randomness injected through
  `BonjourWorld` (`host`, `entropy`).
- `TCPListener` (`TCP`) and `TCPListener.nio` (`TCPNIO`): accepting TCP connections as a value, reporting
  `.bound(port:)` then `.accepted(_:from:)`; `TCPError.listenFailed`.
- `MDNS.advertise(_:configuration:until:)`: a Multicast DNS responder (RFC 6762 §8–§10) for advertising DNS-SD
  services from any platform, Linux included. `MDNSResponder.step` is a pure `Stateful` state machine: probing with
  renaming on conflict and the simultaneous-probe tie-break, announcing, answering (additionals, known-answer
  suppression, unicast and legacy replies) and goodbyes. The random first-probe delay is a `Gen`
  (`MDNSResponderConfiguration.randomProbeDelay()`).
- `PTP`: IEEE 1588-2019 Precision Time Protocol over UDP. `PTPCodec` (`Convert` values) reads and writes Sync,
  Delay_Req, Follow_Up, Delay_Resp, Announce and Signaling messages with their TLVs; `PTPTimeTransmitter` and
  `PTPTimeReceiver` are `Stateful` steps (two-step Sync, end-to-end delay, best-transmitter choice); `PTPMaths` gives the
  offset and path delay; `PTPClock` is a `Clock` running on the measured time; `PTPSession` runs either role over a
  `UDPTransport`, taking arrival times from `Datagram.receivedAt` when present. Roles use IEEE 1588g-2022's names.
- `NetworkServer`: WebSocket routes. `WebSocketRoute` runs a session (`(Request, Publisher<WebSocketMessage, Never>) ->
  Reader<Env, Publisher<WebSocketMessage, Never>>`) on each upgraded connection, with subprotocol negotiation; pass them
  to `startServer(…, webSockets:)`, which keeps plain HTTP on the router.
- `SSE`: Server-Sent Events (WHATWG HTML §9.2) as a pure codec: `SSEMessage` (events, comments, retry), an encoder
  (`Convert`) and a chunk-by-chunk decoder (`SSECodec.feed`, a `Stateful` step) that handles CRLF/LF/CR, a leading BOM
  and lines split across reads.
- `NetworkServer`: streamed responses. `Response(status:headers:stream:)` sends a `Publisher<Data, Never>` with chunked
  encoding and cancels it when the client disconnects; `Response.eventStream(_:headers:)` serves `SSEMessage`s as
  `text/event-stream`.
- `UDP`: received datagrams say when they arrived (`Datagram.receivedAt`: a `DatagramTimestamp`, either the kernel's
  wall-clock time or a reading of an injected clock). Sockets keep at most `UDPSocket.bufferLimit` (4,096) unread
  datagrams, dropping the oldest, so a stalled reader can't grow memory without bound.
- `UDPNIO`: stamps each received datagram from the world's clock.
- `UDPPosix`: a `UDPTransport` over plain POSIX sockets with kernel receive timestamps (`SO_TIMESTAMPNS` on Linux and
  Android, `SO_TIMESTAMP` on Apple platforms), for PTP's event port. Reads run on an injected `DispatchQueue` through a
  dispatch source, with no blocked thread. Apple platforms, Linux and Android; empty on Windows.
- `Convert` composes as an arrow, from FP 4.1.0: `first >>> second` (and `<<<`, `andThen`) runs `second` on `first`'s
  output, stopping at the first failure.
- `PropertyList`: a typed, `Sendable` property list value (`PropertyList`, with prisms) and a pure binary plist
  (`bplist00`) codec, `BinaryPropertyListCodec`, needing no Foundation. Deterministic output (sorted keys); the decoder
  rejects cycles, missing references, non-string keys and nesting deeper than 128.
- `TLV8`: HomeKit's TLV8 codec (`TLV8Codec`), splitting values over 255 bytes into fragments and joining them again.
- `SDP`: a lossless SDP (RFC 4566) codec (`SDPCodec`) over `SessionDescription`, keeping unknown lines in order.
- `EncryptedStream`: HomeKit's encrypted-stream framing (AirPlay 2 after pair-verify). `EncryptedFraming` seals and
  opens 1,024-byte ChaCha20-Poly1305 frames as pure `Stateful` steps over per-direction counters;
  `EncryptedFraming.layer(_:)` is the framing as a `ByteStreamLayer` for `RTSPClient.session(to:headers:layer:requests:)`,
  its counters kept in the session's state. The cipher (`ChaChaPoly`) is injected; no crypto dependency.
- `TCP`: a protocol-neutral TCP client connection (`TCPTransport`, `TCPConnection`, `TCPEndpoint`, `TCPError`), shaped
  like `UDP`. `TCPNIO` supplies it over SwiftNIO (`TCPTransport.nio`, with `TCP_NODELAY`).
- `RTSP`: an RTSP (RFC 2326) client. `RTSPCodec` reads and writes requests and responses (any method and URI, so
  AirPlay's own requests too) and splits a byte stream into messages. `RTSPClient.session` is a stream transducer over
  the pure `RTSPClientMachine`: `CSeq` numbering, persistent headers, the server's `Session` id, and responses matched
  to requests by `CSeq`. `session(to:headers:layer:requests:)` runs the bytes through a `ByteStreamLayer` (new in
  `TCP`: a pure, stateful transformation each way, such as encryption), whose state the session keeps in its own `scan`.
- `AirPlay`: AirPlay 1 and 2 control packets as `AirPlayControlPacket` (sync `0xD4`, anchor `0xD7`, resend request
  `0xD5` and response `0xD6`, timing `0xD2`/`0xD3`), with `AirPlayControlCodec` (`Convert` values) reading the header through `RTPCodec.headerBits`. Layouts from
  shairport-sync.
- `Core`: `curry` for 3- to 7-argument functions, for applicative building into memberwise initialisers.
- `RTP`: RTP data packets (RFC 3550). `RTPCodec`: the `RTPPacket` codec as `Convert` values with `RTPDecodingError` /
  `RTPEncodingError`; `RTPSender`, a `Stateful` sender with wrapping sequence numbers and timestamps and a random start
  from FP's `Gen`; `RTPSerial` wrap-aware comparison; `RTPFraming` length-prefixed stream framing (RFC 4571, and the
  inclusive-length variant AirPlay 2 buffered audio uses); `RTPSession.send`, which sends a media stream over a
  `UDPTransport` with optional real-time pacing on a Hourglass clock, reporting per-packet failures as
  `RTPSendDiagnostic`. Tested against a stream captured from FFmpeg.
- RTCP in `RTP` (RFC 3550 §6): `RTCPCodec` for compound datagrams and single packets of SR, RR, SDES, BYE and APP
  (other types kept raw), report blocks with 24-bit signed loss through an `Iso`, `NTPTimestamp`, and `RTCPSenderStatistics` (a `Stateful` packet and
  octet count that builds sender reports). The adaptive report interval (§6.3) is left to the caller. Uses FP's
  `FPMacros` (`@Lenses`, `@Prisms`).
- `BonjourService` browses and resolves on Linux and Android: `bonjourBrowserStream(serviceType:domain:configuration:)` and
  `bonjourResolve(_:timeout:configuration:)` emit the same events as on Apple, over `MDNS` and `UDPNIO`, as
  `Reader<BonjourWorld, Publisher<…>>` (`BonjourWorld.nio(_:)`). Advertising is still Apple-only.
- `MDNS`: a pure Swift mDNS / DNS-SD querier (RFC 6762/6763). `DNSCodec`: the `DNSMessage` codec as `Convert` values (name
  compression, unknown record types kept), `MDNSQuerier` as a `Stateful` state machine (record cache, TTL expiry,
  goodbyes, cache-flush, query backoff, known-answer suppression), and `MDNS.browse` / `MDNS.resolve` sessions over a
  `UDPTransport` and a Hourglass clock, reporting non-fatal problems as `MDNSDiagnostic` values. New dependency:
  Hourglass.
- `UDP`: a protocol-neutral UDP transport (`UDPTransport`, `UDPSocket`, `Datagram`, `UDPBinding` with reuse,
  broadcast and multicast). `UDPNIO`: its SwiftNIO backend, `UDPTransport.nio` over a `UDPNIOWorld`.
- `MDNS`: cache-maintenance queries (RFC 6762 §5.2). A cached record is asked for again at 80, 85, 90 and 95% of its
  TTL when no fresh copy arrived, so a long-running browse no longer drops a service whose only answer was lost
  between two backed-off periodic queries. `MDNSCacheEntry.refreshes` counts the points passed;
  `MDNSQuerier.refreshPoints` lists them.
- `UDPMulticast.interface`: the IPv4 address of the local interface to join IPv4 groups on and send multicast from
  (SwiftNIO and POSIX transports). `nil`, the default, keeps the system's choice.
- `MDNSWorld.interface`, `MDNS.binding(interface:)` and `BonjourWorld.nio(_:interface:)` (Linux, Android): choose the
  network mDNS uses on a machine with several up, such as a Raspberry Pi on both Ethernet and Wi-Fi.
- `Core`: record codecs in the monadic-biparser style. `at(_:)` makes a codec print one field of a larger value,
  `apply(_:)` combines fields applicatively (`Biparser.pure(curry(T.init)).apply(…).apply(…)`), and
  `BinaryCodec.reserved(_:)` skips reserved bytes when parsing and prints zeros.
- `RTSPCodec.startLine` and `RTSPStartLine`: the request line and status line of RTSP (and HTTP) as one `TextCodec`.
  The RTSP decoder and encoders read and write start lines through it; their errors are unchanged.
- `PTPCodec.codec` and `PTPCodec.tlvCodec`: PTP messages and TLVs described once, as `BinaryCodec`s, for both
  directions.

### Changed
- SonyCamera matches a real ILCE-7RM5 in PC Remote mode over USB (#92):
  - setting a property is `SetExtDevicePropValue` (0x9205) with the bare value; the camera applies it shortly after.
  - the shutter is `ControlDevice` (0x9207) on S1 (0xD2C1) and S2 (0xD2C2), down then up.
  - a live-view frame is `GetObject` of 0xFFFFC002; `SonyCodec.liveViewJPEG` reads the JPEG's offset and size from
    its header. `startLiveView`/`stopLiveView` no longer talk to the camera.
  - a capture announced by Sony's object-added event (0xC201) is downloaded like the standard one.
- `PTPLink.imageCapture`: an operation the camera doesn't know (no response container, no error) answers
  `OperationNotSupported` instead of ending the session. (#92)
- Raw values that were wrong for the camera now carry the codes it reports (#92):
  - `SonyDeviceProperty.whiteBalance` 0xD220 → 0x5005, `shutterSpeed` 0xD21F → 0xD20D, `focusMode` 0xD253 → 0x500A,
    `meteringMode` 0xD255 → 0x500B, `flashMode` 0xD258 → 0x500C, `driveMode` 0xD25A → 0x5013.
  - `SonyOperationCode.controlDevice` 0x920F → 0x9207.
  - The deprecated aliases point at their replacements' codes: `setDevicePropsValue` 0x920A → 0x9205,
    `apertureValue` 0xD21E → 0x5007, `exposureIndex` 0xD21D → 0xD21E, `exposureMode` 0xD259 → 0x500E.
  Code that stored or compared the old raw values gets the new ones.
- **Breaking:** TLV8 is described once as a `BinaryCodec` (`TLV8Codec.codec`). `TLV8DecodingError` is now `TLV8Error`
  (`.malformed(ParseError<Int>)`), and `TLV8Codec.encoder` fails with it instead of `Never`.
- **Breaking:** NetworkServer's routing DSL is replaced by `HTTPRouting` routes. `get`, `post`, `put`, `patch`,
  `delete`, `head`, `options`, `receive`, `when`, `ignoreBody`, `decodeBody(using:)`, `response`, `RouteParam`,
  `Route<URLParams, QueryParams>`, `MatchedRoute`, `TypedRequest` and the `RouteMatcher` / `BodyDecoder` /
  `ResponseHandler` / `RoutePipeline` aliases are gone. A router is `Router.route(_:handle:)` (or `respond:`) over a
  `Route<R>`; the handler gets the matched value and the `Request`, and decodes a body with `Request.decodeBody(as:)`.
  `WebSocketRoute` takes a `Route` instead of a `"/path/:param"` pattern; a route that captures a value passes it
  to the session.
- MQTT's `MQTTDecodingError` and `MQTTEncodingError` prisms are generated by `@Prisms` instead of written by hand; `prism.binary` is unchanged.
- **Breaking:** requires FP 4.1.0, ReactiveConcurrency 3.0.0 and Hourglass 1.1.0, whose naming changes reach the
  public API: `Reader.run` (was `runReader`), `Stateful.run` returning `(value:, state:)` (was `runStateful`), and
  `runInPlace(&state)` for in-place runs.
- **Breaking:** `Convert`, `ByteEncoder`, `DataEncoder` / `DataDecoder` and their factory protocols now come from FP
  (`Convert` is FP's `ReaderTResult` alias), and so do the `JSONEncoder` / `JSONDecoder` conformances: import FP to use
  them. Core keeps only `guarded(_:)`. `ResponseError.json` and `Result.json` take `Encodable & SendableMetatype`.
- **Breaking:** `ByteParser<A, E>` is FP's `Parser` over bytes (was a `StatefulTResult` alias); Core's binary primitives
  and combinators now extend `Parser`. `BinaryParser<A>` requires `A: Sendable`.
- **Breaking:** `UDPNIOWorld` and `UDPPosixWorld` take an `AnyClock<Duration>`, erased by the caller, so building a
  world no longer reads the clock.
- Sessions use ReactiveConcurrency's `Publisher.now(clock:)` and `timer(every:clock:firstTick: .immediately)` instead of
  local stand-ins. Where inner publishers must overlap (MQTT connections on a broker, Sony discovery's resolves and
  probes) they use `mergeMap`, since ReactiveConcurrency 3's `flatMap` concatenates.
- `Request.decodeBody(as:)` requires the decoded type to be `Sendable`, like the routing DSL's bodies already do.
- **Breaking:** NetworkServer's `startServer(host:port:router:webSockets:maximumWebSocketMessageSize:)` is now
  `HTTPServer.start(host:port:router:webSockets:maximumWebSocketMessageSize:)`, where `HTTPServer<Env>` is
  `Reader<Env, Result<Void, Error>>`. The routing DSL (`get`, `post`, `response`, `when`, …) stays as free functions
  for now: its steps are function types, which Swift can't extend, and it will be redesigned on FP's parser/printer.
- **Breaking:** HTMLTemplating's free functions moved onto the types they return. `render(_:_:)` is now
  `HTMLTemplate.render(_:_:)` and `loadTemplate(_:)` is now `HTMLTemplate.load(_:)`, where
  `HTMLTemplate<Output>` is `ReaderTResult<HTMLEnvironment, TemplateError, Output>`. `esc(_:)` and `escAttr(_:)` are
  now `String.htmlEscaped(_:)` and `String.htmlAttributeEscaped(_:)`.
- **Breaking:** Multipeer's browser and advertiser are `Reader`s of a new `MultipeerWorld`, like `Bonjour`:
  `multipeerBrowserStream(myselfAsPeer:serviceType:)` is now `Multipeer.browse(myselfAsPeer:serviceType:)` and
  `multipeerAdvertiserStream(myselfAsPeer:serviceType:discoveryInfo:)` is now
  `Multipeer.advertise(myselfAsPeer:serviceType:discoveryInfo:)`, both run with `.runReader(.live)`. The world holds the
  browser and advertiser factories. They no longer hop to `DispatchQueue.main` to start: MultipeerConnectivity only
  needs the main run loop running, whichever thread starts it, so the hop did nothing; start and stop now both happen
  on subscription and cancellation (#66).
- `UDPNIOWorld(group:clock:)` takes the clock that stamps received datagrams. `BonjourWorld.nio(_:)` takes only
  that world and times the querier with the same clock.
- **Breaking:** minimum platforms are now macOS 14, iOS 17, tvOS 17 and watchOS 10 (custom `SerialExecutor`s need
  them).
- **Breaking:** `bonjourBrowserStream(serviceType:domain:)` and `bonjourResolve(_:timeout:)` return
  `Reader<BonjourWorld, Publisher<…>>` on Apple platforms too. `BonjourWorld` creates the `NWBrowser` and `NetService`
  and says where they run (`BonjourWorld.network(_:queue:runLoop:)`): the browser's `DispatchQueue`, which was
  hard-coded to `.main`, and a `RunLoopActor` for `NetService` (`.main` in apps, `.thread()` in command-line
  tools): an actor whose `RunLoopExecutor` runs its jobs on a running run loop. The `params:` argument moves to
  `network(_:queue:runLoop:)`, and `bonjourBrowserStream(browser:)` is removed: a custom browser comes from
  `BonjourWorld(browser:browserQueue:resolver:resolverRunLoop:)`.
- **Breaking:** the Bonjour entry points are static functions on `Bonjour<Output, Failure>`, a typealias for
  `Reader<BonjourWorld, Publisher<Output, Failure>>`, instead of free functions: `Bonjour.browse(serviceType:domain:)`
  (was `bonjourBrowserStream`), `Bonjour.resolve(_:timeout:)` (was `bonjourResolve`) and
  `Bonjour.listen(serviceType:serviceName:port:txt:until:)` (was `bonjourListenerStream`). Namespacing keeps them
  from clashing with same-named functions in other modules.
- **Breaking:** `Bonjour.listen(serviceType:serviceName:port:txt:until:)` is one contract on every platform:
  it returns `Bonjour<BonjourListenEvent, BonjourListenError>`, takes the port as `UInt16`
  (0 for any), the TXT record as `[String: String]`, and an `until:` publisher that withdraws the service (the stream
  then emits `.unregistered` and finishes). On Apple platforms the listener and its queue come from `BonjourWorld`
  (`listener:` / `listenerQueue:`, set by `network(_:queue:runLoop:)`), so `params:` and
  `bonjourListenerStream(listener:)` are removed. `.registered` becomes `.registered(name:)`, the name the service
  got after any conflict.
- **Breaking:** `BonjourConnection` is a value (`receive`, `send`, `close`), like `TCPConnection`. It no longer closes
  in `deinit`: the connection closes when its `receive` subscription ends or `close()`'s publisher runs.
- **Breaking:** on Linux and Android `BonjourWorld` is a struct, no longer an alias of `MDNSWorld`: `mdns` (UDP
  socket and clock), `listener`, `host` and `entropy`. `BonjourWorld.nio(_:)` keeps its signature.
- CHANGELOG entries are fragments in `.changelog/`, one file per pull request, gathered into a version section by
  the release workflow (`scripts/changelog-release.py`), so parallel pull requests no longer conflict. The missing
  sections for 0.7.0 to 0.10.0 are restored from the tags and commit history.
- README and DocC brought up to date for 1.0: every product in the packages list, platform table and install list
  (`Multipeer`, `PTP`, `PTPIP`, `SonyCamera` were missing), Bonjour advertising on Linux and Android, Core's
  `Convert` as FP's alias with the new `BinaryCodec`/`TextCodec`, and the design principles.
- **Breaking:** `PTPCodec.decoder`, `.encoder`, `.tlvs` and `.tlvEncoder` are built from the one codec and fail with
  `PTPCodecError.malformed(ParseError<Int>)`, which names what was expected and where. `PTPDecodingError`,
  `PTPEncodingError`, `PTPWire`, `PTPWriter`, `PTPParser`, `PTPEncoder`, `Nibbles` and `TimestampFields` are gone;
  `PTPDiagnostic.undecodable` and `.unencodable` carry `PTPCodecError`.

### Deprecated
- `SonyOperationCode.getSDIExtDeviceInfo`, `getDevicePropsDesc`, `getDevicePropsValue`, `setDevicePropsValue`,
  `getLiveViewFrame`; `SonyDeviceProperty.liveViewStatus`, `apertureValue`, `exposureIndex`, `exposureMode`;
  `SonyCodec.liveViewStatus`. They named the wrong codes; each points at its replacement. (#92)

### Removed
- `SonyDeviceProperty.captureReadyState` (0xD209), `focusFound` (0xD21C), `lensMount` (0xD24B) and `aspectRatio`
  (0xD25C): an ILCE-7RM5 doesn't report them. `SonyDeviceProperty(rawValue:)` still reaches any code. (#92)
- `SonyControl`'s old button codes (0x0003–0x2001) and `SonyOperations.control(_:)`/`liveView(_:)`, which an a7R V
  rejects. Use `SonyControl.shutterHalf`/`shutterFull` with `SonyOperations.control(_:down:)`. (#92)

### Fixed
- `PTPImageCaptureDiscovery.cameras()` no longer crashes on the iOS Simulator, where ImageCaptureCore can't be asked
  for control of cameras: it finds none.
- NetworkServer builds without Sendable warnings: the HTTP and WebSocket channel handlers reach their
  `ChannelHandlerContext` from other threads' closures through `NIOLoopBound`, which checks they are back on the
  channel's event loop.
- `Bonjour.resolve` on Apple platforms stops its `NetService` as soon as the subscriber cancels, instead of letting it
  run, and keep its run loop busy, until the timeout.
- `bonjourResolve` on Apple platforms no longer hangs in command-line tools or when called from Swift concurrency
  threads: the resolve is isolated to the world's `RunLoopActor`, so `NetService` is scheduled on a run loop that is
  running instead of on the calling thread's, which never ran.

### Performance
- PTP encoding takes about 3.7 times as long as the hand-written encoder it replaced (printing's per-field overhead in
  FP 4.0, FP#146), and decoding about 1.25 times. At PTP's few messages a second this doesn't matter.

## [0.10.0] - 2026-11-21

### Added
- `wss://` for the swift-nio WebSocket: `WebSocketConnection.nio(…, tls:)` and `Listener.nioWebSocket(…, tls:)` take a
  swift-nio-ssl `TLSConfiguration` (`nil` for plain `ws://`).
- TLS for `Transport.nio` and `Listener.nio` (swift-nio-ssl `TLSConfiguration`). New dependency: swift-nio-ssl.
- `InMemoryLink` (a transport and listener joined in memory) and `Listener.merge`, so clients and bridges can run in the
  same process as an `MQTTBroker`.
- MQTT 5 enhanced authentication: `BrokerPolicy.challenge` drives AUTH exchanges at CONNECT and for re-authentication;
  the client sends AUTH replies before CONNACK.
- The client follows server redirects (*Use another server* / *Server moved* with a Server Reference) through
  `ClientWorld.redirect`.
- **Breaking:** transports and listeners are built from `Reader`s over their worlds — `NIOWorld` (event loop group) for
  `Transport.nio`, `Listener.nio` and `Listener.nioWebSocket`; `NWWorld` (dispatch queue) for `Transport.nwConnection`
  and `Listener.nwListener`.
- `MQTTClient` is complete: reconnects with exponential backoff (`ReconnectPolicy`), connect timeout, session
  resumption (unacknowledged PUBLISH/PUBREL resent in order; subscriptions renewed when the server lost the session),
  idle-only keep-alive honouring Server Keep Alive, the server's Receive Maximum / Maximum Packet Size / Maximum QoS /
  feature flags (refused requests reported as `ClientEvent.rejected`), topic aliases both ways, own Receive Maximum and
  Topic Alias Maximum. **Breaking:** `ClientWorld` takes a `clock` (monotonic ticks) instead of `keepAliveTimer`;
  `ClientMachine` now emits `RuntimeCommand`s.
- `MQTTBroker`: an MQTT 3.1.1/5 broker as a pure state machine (`BrokerMachine`) with an injected `BrokerPolicy` —
  sessions with expiry, takeover, wills with delay, QoS 0/1/2, retained messages, No Local, subscription identifiers,
  shared subscriptions, topic aliases, flow control, message expiry.
- `MQTTBridge`: forwarding between two brokers by mosquitto-style rules.
- `MQTT`: `ConnectionRuntime` (the effect interpreter shared by client, broker and bridge), `Listener` /
  `BoundListener`, `PropertyRules` (MQTT 5 property validation in the codec, both directions).
- Listeners: `Listener.nio`, `Listener.nioWebSocket` (MQTTNIO) and `Listener.nwListener` (MQTTNWConnection).
- `WebSocketClientNIO`: a swift-nio `WebSocketConnection` factory (HTTP/1.1 upgrade, fragment reassembly, automatic
  pong, masked frames; keys are FP `Gen` values run against the generator of a `WebSocketNIOWorld` supplied through `Reader`) so WebSockets and MQTT over WebSocket work on Linux and Android.
  `Transport.webSocket` accepts a WebSocket publisher with any failure type.
- Android support for every swift-nio target (`NetworkServer`, `MQTTNIO`); CI now builds and tests on an Android
  emulator, and runs the test suite on Windows too.
- `Core`: binary codec building blocks. `ByteParser` (FP's `StatefulTResult` over `ArraySlice<UInt8>`) with
  integer, variable-length integer, UTF-8, `isolate`, repetition and backtracking (`<|>`) combinators;
  `ByteEncoder` (`Convert<A, [UInt8], E>`), now a `Monoid` under `<>` thanks to a new
  `Convert: Monoid where Output: Monoid` conformance. Fallible primitives fail with
  `BinaryParseError` / `BinaryEncodeError`; `embed(_:)` lifts parsers and encoders into a protocol's
  error type through a `Prism`.
- `MQTT`: the MQTT 3.1.1 and 5.0 packet model (all fifteen packet types, every v5 property and reason code),
  a codec for every packet in both directions, topic name/filter validation and matching, `PacketStream`
  for reassembling packets from byte chunks, and the `Transport` witness. Encoding a feature the target
  version cannot express fails with a typed error instead of dropping it.
- `MQTTClient`: the client protocol as a pure state machine (`ClientMachine.step`) — handshake, keep-alive,
  QoS 0/1/2 in both directions, packet identifiers, request queueing, protocol violations — and
  `MQTTClient.session`, a `Reader<ClientWorld, Publisher<ClientEvent, ClientError>>` interpreter.
- MQTT transports, one target each: `MQTTNWConnection` (Network.framework, Apple only), `MQTTNIO`
  (SwiftNIO, Apple + Linux) and `MQTTWebSocket` (binary frames over `WebSocketClient`).

## [0.9.0] - 2026-10-16

### Changed
- **Breaking:** depends on FP 3.0.0 and ReactiveConcurrency 2.0.0.
- **Breaking:** route steps are Kleisli arrows into the `ReaderTPublisher` stack (`RouteEffect<Env, O>`), so `>=>`
  is the stack's lawful bind (RC 2 has no operators on the bare `Reader<Env, Publisher>`). Code written with the
  DSL (`get(…) >=> ignoreBody() >=> response { … }`) is unchanged. `Router.handle(_:)` still returns the plain
  `Reader`; the stack form is `Router.pipeline`.
- **Breaking:** `render` and `loadTemplate` return `ReaderTResult<HTMLEnvironment, TemplateError, String>`, so
  `loadTemplate(name) >>- { render($0, ctx) }` keeps its meaning under FP 3. Leave with `.rawValue` to run it.
- `HTMLEnvironment` is `Sendable`.
- `Router` is a list of routes: `<|>` concatenates, and one publisher tries them in order instead of a chain of
  nested `catch`es. Same fall-through rule (only a 404 falls through).

### Performance
- Templates render into one buffer (`#each` was quadratic), read each fragment once per render, and scan
  `{{ }}` on UTF-8: 3–5.7× faster, allocations down from thousands to tens.
- `esc` / `escAttr` escape in one pass and return the input when there is nothing to escape: 3.8–8.8× faster.
- Routes split their path pattern once, `Request.path` is stored, and request bodies are not copied per chunk.
  Routing a request is 2.2× faster when the first route matches.

## [0.8.0] - 2026-07-22

### Changed
- Depends on FP 2.2.0 and ReactiveConcurrency 1.1.0.

## [0.7.1] - 2026-07-19

### Changed
- Depends on FP 2.x and ReactiveConcurrency 1.0.

## [0.7.0] - 2026-07-07

### Changed
- **Breaking:** Combine is gone from every module; streams are ReactiveConcurrency `Publisher`s, including the
  delegate bridges (Multipeer, WebSocket), and the HTTP requesters are unified into one `HTTPClient`.
- `MultipeerSession` and WebSocket streams multicast to every subscriber.
- The package builds on Windows (`NetworkServer` is gated on `NIOCore`).

### Added
- `NetworkClient`: HTTP client decorators — override, record, replay and delay.

### Fixed
- `NetworkClient` imports `FoundationNetworking` for `URLRequest` / `HTTPURLResponse` on Linux and Windows.

## [0.6.0] - 2026-07-05

### Added
- `WebSocketClient` and `BonjourService` products.
- Bonjour APIs: `bonjourBrowserStream(browser:)`, `bonjourResolve`, and a `ServiceDescription` bridge.

### Changed
- Migrated the async surface from ZIO to `Reader<Env, Publisher>` with `DeferredTask` / `Publisher`.
- `WebSocketConnection` and `BonjourConnection` are now classes with ARC-managed lifetimes.
- Swift 6.3 / Xcode 26.5; test suites migrated to `Reader<Env, Publisher>`.

## [0.5.0] - 2026-05-21

### Added
- `NetworkServer` — embedded swift-nio HTTP server with a typed functional routing DSL.

## [0.4.0] - 2026-05-18

### Added
- `Multipeer` and the core HTTP client/templating packages.

## [0.1.0] - 2026-04-24

- Initial release.

[Unreleased]: https://github.com/luizmb/NetworkTools/compare/v0.11.0...main
[0.11.0]: https://github.com/luizmb/NetworkTools/compare/v1.0.0...v0.11.0
[1.0.0]: https://github.com/luizmb/NetworkTools/compare/v0.10.0...v1.0.0
[0.10.0]: https://github.com/luizmb/NetworkTools/compare/v0.9.0...v0.10.0
[0.9.0]: https://github.com/luizmb/NetworkTools/compare/v0.8.0...v0.9.0
[0.8.0]: https://github.com/luizmb/NetworkTools/compare/v0.7.1...v0.8.0
[0.7.1]: https://github.com/luizmb/NetworkTools/compare/v0.7.0...v0.7.1
[0.7.0]: https://github.com/luizmb/NetworkTools/compare/v0.6.0...v0.7.0
[0.6.0]: https://github.com/luizmb/NetworkTools/compare/v0.5.0...v0.6.0
[0.5.0]: https://github.com/luizmb/NetworkTools/compare/v0.4.0...v0.5.0
[0.4.0]: https://github.com/luizmb/NetworkTools/compare/v0.1.0...v0.4.0
[0.1.0]: https://github.com/luizmb/NetworkTools/releases/tag/v0.1.0
