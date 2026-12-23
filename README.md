# NetworkTools

[![CI](https://github.com/luizmb/NetworkTools/actions/workflows/ci.yml/badge.svg)](https://github.com/luizmb/NetworkTools/actions/workflows/ci.yml)
[![Documentation](https://img.shields.io/badge/docs-online-blue)](https://ios.lu/NetworkTools)
[![Swift 6.3+](https://img.shields.io/badge/swift-6.3%2B-orange)](https://swift.org)
[![License](https://img.shields.io/badge/license-Apache%202.0-blue)](LICENSE)

**[→ Full API Documentation](https://ios.lu/NetworkTools)**

A suite of Swift packages for networking: HTTP client and server, WebSockets, Bonjour and mDNS, UDP and TCP transports, RTSP, RTP, PTP, AirPlay's wire formats, Sony cameras over PTP/IP, MQTT, and the codecs they share. Built on functional programming principles using [`FP`](https://github.com/luizmb/FP): every public API uses `Reader` for dependency injection, `Result` for error handling, and [ReactiveConcurrency](https://github.com/luizmb/ReactiveConcurrency)'s `Publisher` (a cold, lazy, composable async stream) for async work. Protocols are pure state machines and codecs; sockets, clocks and randomness are injected. No Combine, no force-unwraps, no `fatalError`, no silent failures.

**Platforms:** macOS 14+, iOS 17+, tvOS 17+, watchOS 10+

---

## Packages

- [Core](#core) — codec layer shared by the other packages: `DataEncoder`/`DataDecoder` and their factories, binary parsers and encoders, and `BinaryCodec`/`TextCodec` (one description that parses and prints)
- [HTMLTemplating](#htmltemplating) — file-based HTML template engine with `{{}}` directives
- [Multipeer](#multipeer) — `MultipeerConnectivity` wrapper exposing advertiser/browser/session events as `Publisher`s
- [NetworkClient](#networkclient) — composable HTTP client: one `HTTPClient` type + pure decorators for mocking, recording, and replaying
- [HTTPRouting](#httprouting) — routes that both match requests and build them, from one description (invertible syntax)
- [NetworkServer](#networkserver) — embedded NIO-backed HTTP server serving `HTTPRouting` routes, with streamed responses (Server-Sent Events via `SSE`) and WebSocket routes
- [WebSocketClient](#websocketclient) — full-duplex WebSocket client exposing a `WebSocketConnection` with `Publisher`-based receive/send; `WebSocketClientNIO` opens one over swift-nio
- [BonjourService](#bonjourservice) — Bonjour discovery and advertising exposed as `Publisher` streams; browse and resolve on Linux and Android through `MDNS`
- [UDP](#udp) — protocol-neutral UDP datagram transport (`UDP`), with SwiftNIO (`UDPNIO`) and POSIX (`UDPPosix`, kernel receive timestamps) backends
- [TCP and RTSP](#tcp-and-rtsp) — protocol-neutral TCP connections (`TCP`, `TCPNIO`) and an RTSP client (`RTSP`)
- [EncryptedStream](#encryptedstream) — HomeKit's ChaCha20-Poly1305 framing over any TCP connection; cipher injected
- [MDNS](#mdns) — pure Swift mDNS / DNS-SD querier (RFC 6762/6763): DNS codec and query state machine, run over `UDP`
- [AirPlay](#airplay) — AirPlay 1 and 2 control packets (sync, anchor, resend, timing) — pure
- [Body codecs](#body-codecs) — binary property lists (`PropertyList`), HomeKit TLV8 (`TLV8`) and SDP session descriptions (`SDP`) — pure
- [RTP](#rtp) — RTP and RTCP (RFC 3550): codecs, sender state machine, receiver statistics, sequence comparison, stream framing (RFC 4571) and a UDP sender
- [PTP](#ptp) — IEEE 1588 Precision Time Protocol: codec, time transmitter and time receiver as pure state machines, and a session over `UDP` (AirPlay 2's clock)
- [PTP/IP and Sony cameras](#ptpip-and-sony-cameras) — ISO 15740 over IP (`PTPIP`): codecs and a pure session machine with drivers; Sony's capture, download, live view and discovery (`SonyCamera`)
- [MQTT](#mqtt) — MQTT 3.1.1 and 5: packet model and codec, client (`MQTTClient`), broker (`MQTTBroker`) and bridge (`MQTTBridge`) as pure state machines, and one target per transport (`MQTTNWConnection`, `MQTTNIO`, `MQTTWebSocket`)

---

## Platform Support

What **works** on each platform. Every ✅ is built and tested in CI on that platform (macOS, Linux,
Android on an emulator, Windows); ❌ means the product does nothing there.

| Product | Apple | Linux | Android | Windows | Notes |
|---|:---:|:---:|:---:|:---:|---|
| **Core** | ✅ | ✅ | ✅ | ✅ | Pure `FP` + Foundation |
| **HTMLTemplating** | ✅ | ✅ | ✅ | ✅ | Pure `FP` + Foundation |
| **NetworkClient** | ✅ | ✅ | ✅ | ✅ | `URLSession` (`FoundationNetworking` off Apple) |
| **HTTPRouting** | ✅ | ✅ | ✅ | ✅ | Request routes that parse and print — pure `FP` |
| **NetworkServer** | ✅ | ✅ | ✅ | ❌ | swift-nio; `NIOPosix` has no Windows support |
| **SSE** | ✅ | ✅ | ✅ | ✅ | Server-Sent Events codec — pure |
| **WebSocketClient** | ✅ | ✅ | ✅ | ❌ | `URLSessionWebSocketTask` on Apple; anywhere else through `WebSocketClientNIO` |
| **WebSocketClientNIO** | ✅ | ✅ | ✅ | ❌ | swift-nio WebSocket (`ws://` and `wss://`) |
| **Multipeer** | ✅ | ❌ | ❌ | ❌ | `MultipeerConnectivity` |
| **BonjourService** | ✅ | ✅ | ✅ | ❌ | `Network` / `NetService` on Apple; browse, resolve and advertise through `MDNS` + `UDPNIO` (and `TCPNIO` for the listener) on Linux and Android |
| **UDP** | ✅ | ✅ | ✅ | ✅ | Transport abstraction — pure |
| **UDPNIO** | ✅ | ✅ | ✅ | ❌ | swift-nio UDP: unicast, broadcast, multicast |
| **UDPPosix** | ✅ | ✅ | ✅ | ❌ | POSIX sockets with kernel receive timestamps (`SO_TIMESTAMPNS` / `SO_TIMESTAMP`) |
| **TCP** | ✅ | ✅ | ✅ | ✅ | Transport abstraction — pure |
| **TCPNIO** | ✅ | ✅ | ✅ | ❌ | swift-nio TCP client connections |
| **EncryptedStream** | ✅ | ✅ | ✅ | ✅ | Encrypted framing — pure; the cipher is injected |
| **RTSP** | ✅ | ✅ | ✅ | ✅ | Message codec and client session — pure; connections need a `TCPTransport` (none runs on Windows yet) |
| **MDNS** | ✅ | ✅ | ✅ | ✅ | DNS codec and querier — pure; sockets need a `UDPTransport` (none runs on Windows yet) |
| **AirPlay** | ✅ | ✅ | ✅ | ✅ | Control-packet codec — pure |
| **PropertyList** | ✅ | ✅ | ✅ | ✅ | Typed plist values and a binary plist codec — pure |
| **TLV8** | ✅ | ✅ | ✅ | ✅ | HomeKit TLV8 codec — pure |
| **SDP** | ✅ | ✅ | ✅ | ✅ | Session description codec (RFC 4566) — pure |
| **RTP** | ✅ | ✅ | ✅ | ✅ | RTP and RTCP codecs, sender, framing — pure; `RTPSession` sends over a `UDPTransport` (none runs on Windows yet) |
| **PTP** | ✅ | ✅ | ✅ | ✅ | IEEE 1588 codec and state machines — pure; `PTPSession` runs over a `UDPTransport` (none runs on Windows yet) |
| **PTPIP** | ✅ | ✅ | ✅ | ✅ | PTP/IP codecs, session machine and drivers — pure; sessions need a `TCPTransport` (none runs on Windows yet) |
| **SonyCamera** | ✅ | ✅ | ✅ | ❌ | Sony operations and driver everywhere; discovery needs `BonjourService` (Apple, Linux, Android) |
| **MQTT** | ✅ | ✅ | ✅ | ✅ | Packet model, codec, topic matching — pure |
| **MQTTClient** | ✅ | ✅ | ✅ | ❌ | Connecting needs a transport below; none runs on Windows yet |
| **MQTTBroker** | ✅ | ✅ | ✅ | ❌ | Accepting needs a listener below; none runs on Windows yet |
| **MQTTBridge** | ✅ | ✅ | ✅ | ❌ | Two client sessions |
| **MQTTNWConnection** | ✅ | ❌ | ❌ | ❌ | `Network.framework` client and listener |
| **MQTTNIO** | ✅ | ✅ | ✅ | ❌ | swift-nio TCP client and listener, WebSocket listener |
| **MQTTWebSocket** | ✅ | ✅ | ✅ | ❌ | URLSession on Apple, `WebSocketClientNIO` everywhere it runs |

Products marked ❌ still compile on that platform (their sources are `#if canImport(...)` gated), so
a cross-platform package can depend on them without conditional dependencies.

---

## Installation

```swift
// Package.swift
.package(url: "https://github.com/luizmb/NetworkTools.git", from: "0.11.0")
```

Add individual products to your targets as needed:

```swift
.product(name: "Core",            package: "NetworkTools"),
.product(name: "HTMLTemplating",  package: "NetworkTools"),
.product(name: "Multipeer",       package: "NetworkTools"),
.product(name: "NetworkClient",   package: "NetworkTools"),
.product(name: "HTTPRouting",     package: "NetworkTools"),
.product(name: "NetworkServer",   package: "NetworkTools"),
.product(name: "SSE",             package: "NetworkTools"),
.product(name: "WebSocketClient", package: "NetworkTools"),
.product(name: "WebSocketClientNIO", package: "NetworkTools"),
.product(name: "BonjourService",  package: "NetworkTools"),
.product(name: "UDP",             package: "NetworkTools"),
.product(name: "UDPNIO",          package: "NetworkTools"),
.product(name: "UDPPosix",        package: "NetworkTools"),
.product(name: "TCP",             package: "NetworkTools"),
.product(name: "TCPNIO",          package: "NetworkTools"),
.product(name: "RTSP",            package: "NetworkTools"),
.product(name: "EncryptedStream", package: "NetworkTools"),
.product(name: "MDNS",            package: "NetworkTools"),
.product(name: "RTP",             package: "NetworkTools"),
.product(name: "AirPlay",         package: "NetworkTools"),
.product(name: "PropertyList",    package: "NetworkTools"),
.product(name: "TLV8",            package: "NetworkTools"),
.product(name: "SDP",             package: "NetworkTools"),
.product(name: "PTP",             package: "NetworkTools"),
.product(name: "PTPIP",           package: "NetworkTools"),
.product(name: "SonyCamera",      package: "NetworkTools"),
.product(name: "MQTT",            package: "NetworkTools"),
.product(name: "MQTTClient",      package: "NetworkTools"),
.product(name: "MQTTBroker",      package: "NetworkTools"),
.product(name: "MQTTBridge",      package: "NetworkTools"),
.product(name: "MQTTNWConnection", package: "NetworkTools"),
.product(name: "MQTTNIO",         package: "NetworkTools"),
.product(name: "MQTTWebSocket",   package: "NetworkTools"),
```

---

## HTMLTemplating

A lightweight template engine that resolves `{{variables}}`, loops, conditionals, and includes. The fragment directory is threaded as a `Reader` environment — no stored properties, no singletons.

### Core types

```swift
public struct HTMLEnvironment {
    // Resolves a filename to a URL, or nil if not found.
    // All files use the .template extension: find("row.template") for fragments,
    // find("index.template") for top-level templates.
    public let find: (String) -> URL?
    // Reads a URL's contents, returning an error on failure.
    public let readFile: (URL) -> Result<String, Error>

    // Designated init — supply both for fully custom behaviour.
    public init(find: @escaping (String) -> URL?, readFile: @escaping (URL) -> Result<String, Error>)

    // Direct filesystem: appends the filename to path, reads via String(contentsOf:encoding:).
    public static func live(path: String) -> Self

    // Bundle-based: calls Bundle.url(forResource:withExtension:"template"),
    // reads via String(contentsOf:encoding:).
    public static func live(bundle: Bundle) -> Self

    // Testing: find returns a synthetic URL, readFile always succeeds with the given string.
    public static func mockSuccess(contents: String) -> Self

    // Testing: find returns a synthetic URL, readFile always fails with the given error.
    public static func mockFailure(error: Error) -> Self
}
```

All IO flows through the environment. Neither `HTMLTemplate.render` nor `HTMLTemplate.load` performs IO directly.

```swift
// A template context: keys map to strings, booleans, or lists of sub-contexts.
public typealias Context = [String: TemplateValue]

public indirect enum TemplateValue {
    case string(String)
    case bool(Bool)
    case list([Context])
}

public enum TemplateError: Error {
    case notFound(String)           // template/fragment file not found
    case readError(String, Error)   // I/O error reading the file
}
```

### `HTMLTemplate.render`

```swift
typealias HTMLTemplate<Output> = ReaderTResult<HTMLEnvironment, TemplateError, Output>

static func HTMLTemplate.render(_ template: String, _ context: Context) -> HTMLTemplate<String>
```

The entry point. Returns a `ReaderTResult` stack (wrapping `Reader<HTMLEnvironment, Result<String, TemplateError>>`); leave with `.rawValue` and run it with an `HTMLEnvironment`.

```swift
let env = HTMLEnvironment.live(path: "/path/to/templates")

let result = HTMLTemplate.render("Hello, {{name}}!", ["name": .string("World")])
    .rawValue.run(env)

// result == .success("Hello, World!")
```

### Variable substitution — `{{key}}`

Replaced with the string value of the key, or an empty string if the key is missing or is a list.

```swift
let template = "<title>{{title}}</title><p>{{body}}</p>"
let ctx: Context = [
    "title": .string("My Page"),
    "body":  .string("Welcome!"),
]
let html = try HTMLTemplate.render(template, ctx).rawValue.run(env).get()
// "<title>My Page</title><p>Welcome!</p>"
```

Booleans render as `"true"` or `"false"`:

```swift
HTMLTemplate.render("Active: {{active}}", ["active": .bool(true)]).rawValue.run(env)
// .success("Active: true")
```

### Loops — `{{#each key fragmentName}}`

Renders a fragment file once per item in a list, giving each iteration its own isolated sub-context.

```swift
// fragments/row.html.template:
// <li>{{name}} — {{score}}</li>

let ctx: Context = [
    "players": .list([
        ["name": .string("Alice"), "score": .string("42")],
        ["name": .string("Bob"),   "score": .string("37")],
    ])
]

let template = "<ul>{{#each players row}}</ul>"
let html = try HTMLTemplate.render(template, ctx).rawValue.run(env).get()
// "<ul><li>Alice — 42</li><li>Bob — 37</li></ul>"
```

An empty list produces no output; a missing key is silently skipped.

### Conditionals — `{{#if key fragmentName}}`

Renders a fragment if the key is truthy (non-empty string, `true`, or non-empty list).

```swift
// fragments/badge.html.template:
// <span class="admin">Admin</span>

let template = "<p>{{username}}{{#if isAdmin badge}}</p>"
let ctx: Context = [
    "username": .string("alice"),
    "isAdmin":  .bool(true),
]
let html = try HTMLTemplate.render(template, ctx).rawValue.run(env).get()
// "<p>alice<span class=\"admin\">Admin</span></p>"
```

Falsy values (empty string, `false`, empty list, missing key) produce no output.

### Includes — `{{#include fragmentName}}`

Inserts another fragment file inline, passing the current context through.

```swift
// fragments/header.html.template:
// <header><h1>{{siteName}}</h1></header>

// fragments/footer.html.template:
// <footer>© {{year}}</footer>

let template = """
{{#include header}}
<main>{{content}}</main>
{{#include footer}}
"""
let ctx: Context = [
    "siteName": .string("My App"),
    "content":  .string("<p>Hello</p>"),
    "year":     .string("2025"),
]
let html = try HTMLTemplate.render(template, ctx).rawValue.run(env).get()
```

Includes compose freely — a fragment can itself contain `#include`, `#each`, and `#if` directives. Errors propagate outward through the `Result`.

### HTML escaping

```swift
String.htmlEscaped("<script>alert('xss')</script>")
// "&lt;script&gt;alert('xss')&lt;/script&gt;"

String.htmlAttributeEscaped(#"say "hello""#)
// "say &quot;hello&quot;"
```

`String.htmlEscaped` escapes `&`, `<`, `>`. `String.htmlAttributeEscaped` additionally escapes `"` for use inside HTML attributes.

### Template loader

`HTMLTemplate.load` reads a named `.template` file via the environment and returns the same `ReaderTResult` stack as `HTMLTemplate.render`. Chain them with `>>-` so the environment is injected once and a load failure skips the render:

```swift
let ctx: Context = ["title": .string("Home"), "body": .string("<p>Hello</p>")]

// >>- is the ReaderTResult bind: threads the Result error automatically.
let page = HTMLTemplate.load("index") >>- { source in HTMLTemplate.render(source, ctx) }

// Direct filesystem:
let html = page.rawValue.run(.live(path: "/app/templates"))

// Bundle:
let html = page.rawValue.run(.live(bundle: .main))

// Testing — no filesystem, no bundle:
let html = page.rawValue.run(.mockSuccess(contents: "<p>{{body}}</p>"))
```

### Composing with Reader

Because `HTMLTemplate.render` reads its environment, you can swap the environment entirely without touching the template logic:

```swift
let pageReader: ReaderTResult<HTMLEnvironment, TemplateError, String> =
    HTMLTemplate.render("{{#include layout}}", [
        "title":   .string("Dashboard"),
        "content": .string(bodyHTML),
    ])

// Production: filesystem-based.
let prodHTML = pageReader.rawValue.run(.live(path: "/app/templates"))
// Or bundle-based:
// let prodHTML = pageReader.rawValue.run(.live(bundle: .main))

// Testing: every fragment load succeeds with a fixed string.
let testHTML = pageReader.rawValue.run(.mockSuccess(contents: "<html>{{content}}</html>"))

// Testing: every fragment load fails — verifies error propagation.
let failHTML = pageReader.rawValue.run(.mockFailure(error: URLError(.fileDoesNotExist)))
```

All IO is fully contained in the environment — `HTMLTemplate.render` never touches the filesystem directly.

---

## Core

Shared building blocks used by the other packages: the codec layer. (The `Loading<Success, Failure>` lifecycle enum that used to live here is in [FP's `DataStructure` module](https://github.com/luizmb/FP/blob/main/docs/types/Loading.md).)

### `Convert`, `DataDecoder` and `DataEncoder`

`Convert<Input, Output, Failure>` is FP's alias for `ReaderTResult<Input, Failure, Output>`: a fallible conversion `(Input) -> Result<Output, Failure>` as a first-class value, with everything FP defines for the transformer (functor, applicative, monad, `contramap`, and end-to-end composition with `>>>`). The common codecs have aliases (the first two from FP, the last from NetworkServer):

```swift
// Data -> Result<D, DecodingError>
public typealias DataDecoder<D: Decodable> = Convert<Data, D, DecodingError>

// I -> Result<Data, EncodingError>
public typealias DataEncoder<I: Encodable> = Convert<I, Data, EncodingError>

// [String: String] -> Result<D, DecodingError>
public typealias DictionaryDecoder<D: Decodable> = Convert<[String: String], D, DecodingError>
```

```swift
let userDecoder: DataDecoder<User> = JSONDecoder().dataDecoder(for: User.self)
let albumEncoder: DataEncoder<Album> = JSONEncoder().dataEncoder(for: Album.self)

userDecoder.run(jsonData)     // Result<User, DecodingError>
albumEncoder.run(myAlbum)     // Result<Data, EncodingError>

// Adapt the input before the conversion runs:
let stringDecoder: Convert<String, User, DecodingError> = userDecoder.contramap { Data($0.utf8) }
```

`DataDecoderFactory` / `DataEncoderFactory` are FP protocols that `JSONDecoder` / `JSONEncoder` satisfy (and any custom codec), so the codec is injected as a dependency rather than constructed inline.

> Decoding values flowing through a `Publisher` lives with the client that produces them: see NetworkClient's `Publisher.validateStatusCode()` / `.decode(using:)`.

### Codecs: one description, both directions

`BinaryCodec<A>` is FP's `Codec` over bytes (with `ParseError<Int>`): a single description that both parses and prints. Core adds the byte primitives (`byte`, `integer(_:)` in either byte order, `bytes(count:)`, `remaining`), and FP's structural combinators (`zip`, `many`, `isolate`, `lengthPrefixed(by:)`, `countPrefixed(by:)`, `oneOf`) put them together. `TextCodec<A>` does the same for text, with number syntax: `integer(radix:)` and finite `decimal`.

```swift
let blob = BinaryCodec<[UInt8]>.remaining.lengthPrefixed(by: BinaryCodec<UInt8>.byte)
blob.parseAll([0x02, 0xCA, 0xFE])   // .success([0xCA, 0xFE])
blob.print([0xCA, 0xFE])            // .success([0x02, 0xCA, 0xFE])

TextCodec<Int>.integer(radix: 16).print(255)    // .success("ff")
TextCodec<Double>.decimal.parseAll("-12.5e3")   // .success(-12500)
```

`TLV8` and `HTTPRouting` are written this way. Printing costs more per element than a hand-written encoder in FP 4.0 (FP#146), so formats with many small fields still use the parser and encoder below.

### Binary parsers and encoders — `ByteParser` / `ByteEncoder`

`ByteParser<A, Failure>` is FP's `Parser` over `ArraySlice<UInt8>`, with byte primitives (big/little-endian integers, variable-length integers, UTF-8) and combinators (`ByteParsers.isolate`, `manyUntilEnd`, `count`, `optional`, backtracking `<|>`). MQTT, mDNS, RTP, PTP and PTP/IP are written with it:

```swift
typealias P<A: Sendable> = BinaryParser<A>

let string: P<String> = P<UInt16>.integer(.big) >>- { P<String>.utf8(count: Int($0)) }
string.parseAll([0x00, 0x02, 0x68, 0x69])   // .success("hi")
```

`ByteEncoder<A, Failure>` is `Convert<A, [UInt8], Failure>`. It is a `Monoid` whenever its output is, so encoders compose with `<>`, each field `contramap`-ped onto its encoder:

```swift
typealias Enc<A> = ByteEncoder<A, BinaryEncodeError>

let point: Enc<Point> = Enc<UInt16>.integer(.big).contramap(\.x) <> Enc<UInt16>.integer(.big).contramap(\.y)
point.run(Point(x: 1, y: 2))   // .success([0x00, 0x01, 0x00, 0x02])
```

Fallible primitives fail with `BinaryParseError` / `BinaryEncodeError`. A protocol lifts them into its own error type with `embed(_:)` through a `Prism` onto its `binary` case, and passes the same prism to the combinators that can fail on their own (`isolate`, `manyUntilEnd`, `parseAll(_:errors:)`):

```swift
let errors = MQTTDecodingError.prism.binary
let byte: ByteParser<UInt8, MQTTDecodingError> = BinaryParser<UInt8>.byte.embed(errors)
```

## Multipeer

A `MultipeerConnectivity` wrapper exposing advertiser, browser, and session events as ReactiveConcurrency `Publisher`s.

```swift
import ReactiveConcurrency
import Multipeer

let me = MCPeerID(displayName: "My Device")
let session = MultipeerSession(myselfAsPeer: me)

// Advertise — accept invitations
for await event in Multipeer.advertise(myselfAsPeer: me, serviceType: "myapp").run(.live).values {
    if case .success(.didReceiveInvitationFromPeer(_, _, let accept)) = event {
        accept(true, session.session)
    }
}

// Browse — invite discovered peers
for await event in Multipeer.browse(myselfAsPeer: me, serviceType: "myapp").run(.live).values {
    if case .success(.foundPeer(let peer, _, let browser)) = event {
        _ = await session.inviteTask(peer: peer, browser: browser, context: nil, timeout: 30)
            .firstResultTask().run()
    }
}
```

`Multipeer<Output, Failure>` is `Reader<MultipeerWorld, Publisher<Output, Failure>>`: browsers and advertisers come from the world (`.live` uses MultipeerConnectivity's), so tests can supply their own. MultipeerConnectivity finds peers and calls its delegates only while the **main run loop** runs, whichever thread starts it. Apps always run it; a command-line tool needs an `async main` or `RunLoop.main.run()` (`dispatchMain()` serves the main queue but doesn't run the run loop).

`MultipeerSession` exposes `messagesStream` / `connectionsStream` as **multicast** publishers — backed by RC `PassthroughSubject`, so every subscriber receives every event — plus synchronous `send` and lazy `sendTask`:

```swift
for await msg in session.messagesStream.values {
    if case .data(let data, let peer, _) = msg { handle(data, from: peer) }
}
_ = session.send(Data("hi".utf8), to: peer)   // Result<Void, Error>
```

---

## NetworkClient

A composable, functional HTTP client built on a single requester type — `HTTPClient` — plus pure decorators for mocking, recording, and replaying traffic. Cross-platform (ReactiveConcurrency; no Combine).

### HTTPClient

`HTTPClient` is a pure function `@Sendable (URLRequest) -> Publisher<(Data, HTTPURLResponse), HTTPError>`. Build one with a factory:

```swift
HTTPClient.live(session: .shared)                  // real network
HTTPClient.const(.ok(body: json))                  // a fixed response, built from a StubResponse
HTTPClient.const(.success((data, response)))       // a fixed Result
```

### The typed pipeline

`HTTPClient` returns the raw `(Data, HTTPURLResponse)`; decode on the response `Publisher`:

```swift
let user = HTTPClient.live(session: .shared)(request)
    .validateStatusCode()                          // 2xx -> Data, else .badStatus(code, body)
    .decode(using: JSONDecoder(), type: User.self) // Publisher<User, HTTPError>
```

### Mocking, recording & replaying (decorators)

A decorator is an `Endo<HTTPClient>` — apply it by calling it on a base client, and layer several by **nesting** (`b(a(base))`, where nesting order is execution order):

- **`override(on:use:)`** — route matching requests to another client (a `.const` mock, or a request-derived one). Develop against an endpoint that isn't built yet, or force an empty/500/timeout case.
- **`record(to:)`** — tee every real exchange to a serialized, on-disk `RecordStore` (any encoder: JSON/Plist/XML/YAML; binary IO injected via `BinaryReader`/`BinaryWriter`).
- **`playback(_:)`** — serve recorded responses from a snapshot, **consume-once** (so a polled endpoint replays `pending -> pending -> done`); unmatched requests fall through to the base — turning a flaky shared-staging e2e suite into a deterministic one.
- **`delay(_:when:clock:)`** — add artificial latency to matching responses (injected clock).

```swift
let client = HTTPClient.override(
    on: .method("GET") && .path("/currencies"),
    use: .const(.json(["MXN", "ARS", "COP", "BRL"], encoder: JSONEncoder()))
)(HTTPClient.live(session: .shared))
```

Two composable atoms drive the decorators: `RequestMatch` (`.method`/`.path`/`.query`/`.header`/`.pathRegex`, combined with `&&`/`||`/`!`) and `StubResponse` (`.ok`/`.status`/`.json`/`.failure` + `.withStatus`/`.withHeader`/`.withBody`, composed with `<>`). See the [Mocking, Recording & Replaying](https://ios.lu/NetworkTools/documentation/networkclient/mockingrecordingreplaying) guide for the full walkthrough.

## HTTPRouting

One description of each request shape, used both to **match** requests and to **build** them, so a
server's routes and the links pointing at them can't drift apart. A `Route<A>` is FP's `Codec` over a
request's method, path segments and query items (Rendel and Ostermann's invertible syntax). An app
describes its routes as one enum, and each case comes in through the prism `@Prisms` generates:

```swift
import FPMacros
import HTTPRouting

@Prisms
enum API: Equatable, Sendable {
    case users
    case user(id: Int)
    case search(term: String, page: Int?)
}

let page = Route<Int>.query("page").optional()
let api = Route<API>.oneOf(
    Route.get.path("users").end.map(API.prism.users),
    Route.get.path("users").capture(Route<Int>.segment).end.map(API.prism.user),
    Route.get.path("search").capture(Route<String>.query("q")).and(page).end.map(API.prism.search)
)

api.match(RouteRequest(method: "GET", target: "/users/42?ref=mail"))  // .success(.user(id: 42))
api.request(for: .search(term: "a b", page: 2)).map(\.target)        // .success("/search?q=a%20b&page=2")
```

- `Route.get` / `.post` / … and `.path("api/v1")` match the method and literal segments.
- `Route<Int>.segment` reads the next segment, and `Route<Int>.query("page")` a query item wherever it is,
  as any `LosslessStringConvertible`; `.optional()` makes either optional.
- `capture(_:)` keeps the new value; `and(_:)` pairs it with the previous one (up to three, like a case's
  associated values). `.end` ends the path; query items the route doesn't read are ignored.
- `.map(prism)` makes a route one case of the enum. It backtracks on failure, so `oneOf` tries the next
  case, and prints only its own case. Swift's exhaustive `switch` over the enum is the dispatch.

## NetworkServer

An embedded HTTP server built on swift-nio (`NIOPosix`). A `Router<Env>` is a value: `Router.route(_:handle:)`
serves an `HTTPRouting` route, routers alternate with `<|>`, and `Env` is the environment injected when
the server starts. Handlers get the matched value and the `Request`, and return
`Reader<Env, Publisher<Response, ResponseError>>`, or `Result<Response, ResponseError>` with
`route(_:respond:)` when they need neither the environment nor an effect.

```swift
import HTTPRouting
import NetworkServer
import ReactiveConcurrency

struct Env: Sendable {
    let greeting: String
    let decoder: JSONDecoder
}

struct NewUser: Decodable, Sendable { let name: String }

let router =
    Router<Env>.route(Route.get.path("hello").end) { _, _ in
        Reader { env in Publisher.future { .html(env.greeting) } }
    }
    <|> Router<Env>.route(Route.post.path("users").end) { _, request in
        Reader { env in
            Publisher.future {
                request.decodeBody(as: NewUser.self).run(env.decoder)
                    .mapError { ResponseError.badRequest($0.localizedDescription) }
                    .flatMap { .json(["created": $0.name], encoder: JSONEncoder(), status: .created) }
            }
        }
    }

// `HTTPServer<Env>` is `Reader<Env, Result<Void, Error>>`; the boundary provides the environment.
_ = HTTPServer.start(host: "127.0.0.1", port: 8080, router: router)
    .run(Env(greeting: "hi there", decoder: JSONDecoder()))
```

With an enum of routes (see [HTTPRouting](#httprouting)), one `Router.route(api) { route, request in switch route { … } }`
serves them all, and the compiler checks every case has a handler. Response builders on
`Result<Response, ResponseError>`: `.html`, `.json(_, encoder:)`, `.raw`, `.image`. A request no route
matches falls through `<|>`; a total miss is a `404`.

### Streamed responses and Server-Sent Events

A `Response` can carry a `Publisher<Data, Never>` instead of a body: the server sends each chunk as
it arrives (chunked transfer encoding), ends the response when the publisher finishes, and cancels
it when the client goes away. `Response.eventStream` serves a `Publisher<SSEMessage, Never>` as
`text/event-stream`, written by the `SSE` target's pure codec:

```swift
import SSE

let updates: Publisher<SSEMessage, Never> = status.map { .event(ServerSentEvent(event: "status", data: $0.json)) }
let route = Router<Env>.route(Route.get.path("events").end) { _, _ in .success(.eventStream(updates)) }

// Clients read a stream chunk by chunk:
let (messages, state) = SSECodec.feed(chunk).run(previous)
```

### WebSocket routes

A `WebSocketRoute` is a stream transducer: from the upgrade request and the client's messages to the
messages sent back, waiting for the environment. Its route is an `HTTPRouting` route matched as a `GET`;
when it captures a value, the session gets it. `HTTPServer.start(…, webSockets:)` upgrades matching
requests (SwiftNIO's upgrader, as `MQTTNIO` uses) and keeps plain HTTP on the router. The server closes
the connection when the session's publisher finishes; the client's messages finish when it closes.

```swift
import WebSocketClient   // WebSocketMessage, shared with the client

let room = WebSocketRoute<Env>(Route.get.path("rooms").capture(Route<String>.segment).end, protocols: ["chat.v1"]) {
    name, _, messages in Reader { env in messages.flatMap { env.post($0, to: name) } }
}
_ = HTTPServer.start(port: 8080, router: router, webSockets: [room, .echo(Route.get.path("echo").end)])
    .run(env)
```

---

## WebSocketClient

Full-duplex WebSocket client exposing a **`WebSocketConnection`** — an ARC-managed value whose `receive`, `send`, and `ping` are ReactiveConcurrency `Publisher`s. The socket stays open while a reference is held; the last release (or `close()`) sends a normal-closure frame.

```swift
import ReactiveConcurrency
import WebSocketClient

// `webSocketConnection(with:)` returns a Publisher — nothing touches the network until subscribed.
guard case let .success(conn)? = await URLSession.shared
    .webSocketConnection(with: URL(string: "wss://echo.example.com")!)
    .firstResultTask().run() else { return }

// Send
_ = await conn.send(.text("hello")).firstResultTask().run()

// Receive — multicast via `.share()`, so multiple subscribers each get every message
for await result in conn.receive.values {
    switch result {
    case .success(.text(let text)): print("<-", text)
    case .success(.data(let bytes)): print("<- \(bytes.count) bytes")
    case .failure(let err): print("error:", err)
    }
}

// Close cleanly (also happens automatically when the last reference is released)
conn.close()
```

Custom headers (auth):

```swift
var req = URLRequest(url: URL(string: "wss://api.example.com/ws")!)
req.addValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
guard case let .success(conn)? = await URLSession.shared.webSocketConnection(with: req).firstResultTask().run() else { return }
```

### SwiftNIO — `WebSocketClientNIO`

On Linux and Android (and on Apple platforms, if you prefer swift-nio), `WebSocketClientNIO` opens the same `WebSocketConnection` with an HTTP/1.1 upgrade over swift-nio. Fragmented messages are reassembled, pings are answered, and every client frame is masked. The random handshake and masking keys are FP `Gen` values (`WebSocketKeys`); they run against the generator in a `WebSocketNIOWorld` that the application supplies at its boundary, together with the event loop group. Pass a swift-nio-ssl `TLSConfiguration` for `wss://`, or `nil` for plain `ws://`.

```swift
import NIOPosix
import WebSocketClientNIO

let world = WebSocketNIOWorld(group: MultiThreadedEventLoopGroup(numberOfThreads: 1), random: SystemRandomNumberGenerator())
let conn: Publisher<WebSocketConnection, WebSocketNIOError> = WebSocketConnection
    .nio(host: "192.168.1.20", port: 9001, path: "/mqtt", protocols: ["mqtt"], maximumMessageSize: 1 << 20, tls: nil)
    .run(world)
```

It is a separate product: apps that only need Apple platforms keep the URLSession factory and never link swift-nio.

### Testability

`WebSocketConnection` is a plain value built from injectable closures/publishers, so a mock is a direct construction — no protocol needed:

```swift
let mock = WebSocketConnection(
    receive: .just(.text("hi")),   // Publisher<WebSocketMessage, Error>
    send: { _ in .just(()) },
    ping: .just(()),
    cancel: {}
)
```

---

## BonjourService

Bonjour service **discovery**, **advertising**, and **resolution** — all exposed as ReactiveConcurrency `Publisher` streams. Events carry platform-agnostic value types (`BonjourServiceInfo`, `BonjourConnection`, `ResolvedServiceInfo`), not Apple-specific `NWEndpoint`s.

Browsing, resolving and advertising are `Bonjour.browse`, `Bonjour.resolve` and `Bonjour.listen`. Each returns a
`Bonjour<Output, Failure>`, a typealias for `Reader<BonjourWorld, Publisher<Output, Failure>>`: the effects come in at the
application's boundary, with the same function names, arguments and events on every platform. On Linux and Android
`BonjourWorld` holds the mDNS socket and clock, a TCP listener, the host's name and addresses, and a random number
generator (see below). On Apple platforms it makes the `NWBrowser`, `NetService` and `NWListener` and says where they
run: a `DispatchQueue` for browsers and listeners, and a run loop that is running for `NetService`, which reports only
on one. Build it once, at the application's boundary:

```swift
// An app: its main queue and main run loop are running.
let bonjour = BonjourWorld.network(.tcp, queue: .main, runLoop: .main)
// A command-line tool: its async main doesn't run the main run loop, so resolves get their own thread.
let bonjour = BonjourWorld.network(.tcp, queue: .main, runLoop: .thread())
```

### Browse

```swift
import ReactiveConcurrency
import BonjourService

for await result in Bonjour.browse(serviceType: "_myapp._tcp.").run(bonjour).values {
    switch result {
    case .success(.found(let info)):           print("found:", info.name, info.txt ?? [:])
    case .success(.removed(let info)):         print("gone:", info.name)
    case .success(.updated(let old, let new)): print("updated:", old.name, "->", new.name)
    case .failure(let err):                    print("error:", err)
    }
}
```

### Advertise

`Bonjour.listen` opens a TCP listener and advertises it. Port 0 lets the system choose; `.ready(port:)`
reports the real one. `.registered(name:)` carries the name the service got, which differs from `serviceName` after a
name conflict. When `until` emits, the service is withdrawn: the stream emits `.unregistered` and finishes.

```swift
for await result in Bonjour.listen(
    serviceType: "_myapp._tcp",
    serviceName: "My Device",
    txt: ["version": "1.0"],
    until: quit
).run(bonjour).values {
    switch result {
    case let .success(.ready(port)):         print("listening on port", port ?? 0)
    case let .success(.registered(name)):    print("advertised as", name)
    case let .success(.newConnection(conn)): handleIncomingConnection(conn)
    case .success(.unregistered):            print("withdrawn")
    case let .failure(err):                  print("error:", err)
    }
}
```

### Resolve a discovered service

```swift
// BonjourServiceInfo (from browse) -> ResolvedServiceInfo (IPs, port, TXT)
if case let .success(r)? = await Bonjour.resolve(info).run(bonjour).firstResultTask().run() {
    print("host:", r.host ?? "?", "ips:", r.ips, "port:", r.port ?? 0)
}
```

### Connections

An accepted `BonjourConnection` is a value of three publishers. The connection closes when the `receive`
subscription ends, or when `close()`'s publisher runs:

```swift
for await chunk in conn.receive.values {
    if case .success(let data) = chunk { handle(data) }
}
_ = await conn.send(Data("hello".utf8)).firstResultTask().run()
```

### Linux and Android

`Network` and `NetService` don't exist off Apple platforms, so there `Bonjour.browse` and
`Bonjour.resolve` run the pure Swift [`MDNS`](#mdns) querier over a SwiftNIO UDP socket, and
`Bonjour.listen` runs a SwiftNIO TCP listener plus the MDNS responder. They emit the same
`BonjourBrowseEvent`, `ResolvedServiceInfo` and `BonjourListenEvent` values. There `BonjourWorld` holds every
effect: `mdns` (the UDP socket and clock), `listener` (a `TCPListener`), `host` (the host name and addresses to
advertise, read when a listener starts) and `entropy` (the random number generator for the first probe's delay).
`BonjourWorld.nio(_:)` builds all of them; tests swap any one. The query and responder timing is a plain
`configuration:` argument with an RFC 6762 default:

```swift
import BonjourService
import NIOPosix
import UDPNIO

let group = MultiThreadedEventLoopGroup(numberOfThreads: 1)
let world = BonjourWorld.nio(UDPNIOWorld(group: group, clock: ContinuousClock().eraseToAnyClock()))

for await result in Bonjour.browse(serviceType: "_airplay._tcp.").run(world).values {
    if case let .success(.found(info)) = result {
        let resolved = await Bonjour.resolve(info, timeout: 5).run(world).firstResultTask().run()
        print(info.name, resolved as Any)
    }
}
```

- Browsing finds instances through PTR records, re-querying with RFC 6762 backoff (1 s, doubling to
  one hour) and leaving out answers it already holds. `.removed` comes from a goodbye packet or an
  expired record.
- Resolving reads SRV, TXT, A and AAAA, including records sent in a response's additional section.
  Link-local IPv6 addresses (`fe80::`) are left out of `ips`, since they need an interface name.
- Advertising probes the host and service names, renames on a conflict (`Kitchen (2)`), announces, answers
  queries, and sends goodbye packets when `until` emits. Cancelling the subscription instead stops at once,
  without goodbyes: other hosts drop the records when they expire.
- It uses IPv4 multicast (224.0.0.251:5353), shared with any other responder on the machine
  (Avahi included). IPv6 multicast is not there yet.
- Packets that don't decode, or queries that fail to send, don't stop a browse. `MDNS.browse`
  reports them as `MDNSDiagnostic` values; `BonjourBrowseEvent` has no case for them, so this layer
  drops them.

### IP address helper

```swift
let addr = IP("192.168.1.100")   // .ipv4
let v6   = IP("::1")             // .ipv6
print(addr?.ipString)            // "192.168.1.100"
print(v6?.ipUrlString)           // "[::1]"   <- brackets for URL use
let preferred = [IP("192.168.1.1")!, IP("::1")!].preferredAddress // -> .ipv6(::1)
```

---

## UDP

`UDP` describes a datagram socket as values, so protocols over UDP (mDNS, RTP and PTP) are written
against it and stay free of a socket library. `UDPNIO` opens one with SwiftNIO;
`UDPPosix` opens one with plain POSIX sockets and reads the kernel's receive timestamps.

```swift
import NIOPosix
import UDP
import UDPNIO

let transport = UDPTransport.nio.run(UDPNIOWorld(group: MultiThreadedEventLoopGroup(numberOfThreads: 1), clock: ContinuousClock().eraseToAnyClock()))
let binding = UDPBinding(
    host: "0.0.0.0",
    port: 5_353,
    reuseAddress: true,
    broadcast: false,
    multicast: UDPMulticast(groups: ["224.0.0.251"], ttl: 255, loopback: true)
)

transport.bind(binding)            // Publisher<UDPSocket, UDPError>, cold
// socket.receive: Publisher<Datagram, UDPError>
// socket.send(Datagram(remote: UDPEndpoint(host: "224.0.0.251", port: 5_353), payload: bytes))
// socket.close()
```

Nothing opens until the publisher is subscribed. Failures are `UDPError` (`bindFailed`,
`joinFailed`, `sendFailed`, `receiveFailed`). `UDPTransport.unavailable` fails every bind, for
platforms or tests with no sockets. Each socket keeps at most `UDPSocket.bufferLimit` unread
datagrams, dropping the oldest.

Every received `Datagram` says when it arrived (`receivedAt`):

- **`UDPNIO`:** `.clock(_)`, read from the world's injected clock as the datagram reaches the
  channel, so it includes the event loop's wake-up delay.
- **`UDPPosix`:** `.kernel(sinceEpoch:)`, the kernel's wall-clock arrival time (`SO_TIMESTAMPNS` on
  Linux and Android, `SO_TIMESTAMP` on Apple platforms). Its reads are handled on an injected
  `DispatchQueue`, with no blocked thread:

```swift
import UDPPosix

let world = UDPPosixWorld(queue: DispatchQueue(label: "udp"), clock: ContinuousClock().eraseToAnyClock())
let transport = UDPTransport.posix.run(world)
```

Ports below 1024 (PTP's 319 and 320) need root or, on Linux, `CAP_NET_BIND_SERVICE`.

---

## TCP and RTSP

`TCP` describes a client connection as values (`TCPTransport`, `TCPConnection`), as `UDP` does for
datagrams; `TCPNIO` opens one with SwiftNIO. `RTSP` is an RTSP client written against it: a pure
codec for requests and responses, and a session that numbers requests (`CSeq`), keeps persistent
headers (including the `Session` id the server gives) and matches responses to requests.

```swift
import NIOPosix
import RTSP
import TCP
import TCPNIO

let world = RTSPWorld(transport: TCPTransport.nio.run(TCPNIOWorld(group: MultiThreadedEventLoopGroup(numberOfThreads: 1))))
let requests = Publisher<RTSPRequest, Never>.sequence([
    RTSPRequest(method: .options, uri: "*"),
    RTSPRequest(method: .get, uri: "/info"),     // AirPlay's own requests are ordinary ones
])

RTSPClient.session(to: TCPEndpoint(host: "10.0.1.164", port: 7_000), headers: ["User-Agent": "AirPlay/680.6"], requests: requests)
    .run(world)          // Publisher<RTSPClientEvent, RTSPClientError>
// .response(response, to: request) for each answer, matched by CSeq
```

The session finishes once the requests have finished and every response has arrived, and closes
the connection. The protocol itself is `RTSPClientMachine.step`, a pure `Stateful` step.

`session(to:headers:layer:requests:)` runs the connection's bytes through a `ByteStreamLayer`: a
pure transformation each way with its own state (AirPlay 2's encrypted stream is one). The
session keeps the layer's state in its own `scan`, next to the protocol's, so writes are
transformed in the order they are made and no reference type remembers anything between them.

AirPlay 2 starts in plaintext and turns encryption on after `/pair-verify`. `ByteStreamLayer.switchable`
starts plain and switches when `Stateful.switchOn` runs; `session(to:headers:layer:control:actions:)`
takes requests and layer actions in one ordered stream, so the switch lands between the right requests:

```swift
let encrypted: @Sendable (EncryptedStreamKeys) -> ByteStreamLayer<EncryptedStreamState, TCPError> = { keys in
    EncryptedFraming.layer(keys).run(world).mapError { $0.tcpError }
}
RTSPClient.session(to: speaker, layer: .switchable(encrypted), control: { .switchOn($0, using: encrypted) }, actions: actions)
// actions: .request(pairVerify); once its response is in, .layer(keys), then .request(…)
```

---

## EncryptedStream

After pairing, AirPlay 2 seals its control connection with HomeKit's encrypted-stream framing:
frames of at most 1,024 bytes, each a 2-byte little-endian length (also the additional data),
ChaCha20-Poly1305 ciphertext and a 16-byte tag, with a frame counter per direction as the nonce.
`EncryptedFraming` is the format as two pure `Stateful` steps; the cipher is a pair of pure
functions you supply, so this library needs no crypto package.

```swift
import EncryptedStream

let world = EncryptedStreamWorld(cipher: ChaChaPoly(seal: mySeal, open: myOpen))   // CryptoKit, swift-crypto…
let layer = EncryptedFraming.layer(EncryptedStreamKeys(sending: writeKey, receiving: readKey))
    .run(world)
    .mapError(\.tcpError)

RTSPClient.session(to: endpoint, layer: layer, requests: requests)   // the counters live in the session's scan
```

---

## MDNS

A pure Swift mDNS / DNS-SD querier (RFC 6762, RFC 6763), the Linux and Android backend of
`BonjourService`, also usable on its own.

- **Codec:** `DNSCodec.decoder` and `DNSCodec.encoder` are `Convert` values over bytes, kept apart
  from the `DNSMessage` model, which is plain data. The
  decoder follows name compression, rejects pointers that don't point backwards, and keeps record
  types it doesn't know as raw bytes.
- **Querier:** `MDNSQuerier.step` is a pure `(MDNSQuerierInput) -> Stateful<MDNSQuerierState, [DNSMessage]>`.
  Time arrives as an input, so record expiry, goodbyes, the cache-flush bit, query backoff and
  known-answer lists are tested without sockets or clocks.
- **Session:** `MDNS.browse` and `MDNS.resolve` run the querier over a `UDPTransport`, with a
  Hourglass clock, both supplied through `Reader<MDNSWorld, _>`:

```swift
import Hourglass
import MDNS

let world = MDNSWorld(transport: transport, clock: ContinuousClock().eraseToAnyClock())

MDNS.browse(serviceType: DNSName("_airplay._tcp.local."), configuration: .standard)
    .run(world)   // Publisher<Either<MDNSDiagnostic, [MDNSServiceInstance]>, MDNSError>

MDNS.resolve(instance: DNSName("Kitchen._airplay._tcp.local."), timeout: .seconds(5), configuration: .standard)
    .run(world)   // Publisher<MDNSServiceInstance, MDNSError>: host, port, TXT, addresses
```

Undecodable packets and failed sends arrive on the success side as `MDNSDiagnostic` values, so they
never end a browse; `MDNSError` is kept for a socket that can't open or a resolve that times out.

### Advertising

`MDNS.advertise` makes a host findable over Bonjour from any platform, e.g. a Raspberry Pi that an
iPhone should see. `MDNSResponder.step` is the pure state machine behind it (RFC 6762 §8–§10):

- **Probing:** three probes 250 ms apart for the host name and each service instance. A name
  another host already holds is renamed (`Living Room` → `Living Room (2)`, `pi` → `pi-2`); a
  simultaneous probe is settled by the RFC's tie-break.
- **Announcing:** two announcements 1 s apart, unique records with the cache-flush bit.
- **Answering:** PTR, SRV, TXT and address questions, with the records a resolver needs next as
  additionals, known-answer suppression, unicast replies when asked, and classic DNS replies to
  legacy queriers.
- **Goodbye:** when `until` emits, announced records are withdrawn with TTL 0.

```swift
var rng = SystemRandomNumberGenerator()
let configuration = MDNSResponderConfiguration(probeDelay: MDNSResponderConfiguration.randomProbeDelay().run(&rng))
let advertisement = MDNSAdvertisement(
    host: "raspberrypi",
    addresses: [[192, 168, 1, 50]],
    services: [MDNSAdvertisedService(instance: "Living Room", type: DNSName("_airplay._tcp.local."), port: 7_000, txt: ["model=Pi"])]
)

MDNS.advertise(advertisement, configuration: configuration, until: stop)
    .run(world)   // Publisher<Either<MDNSDiagnostic, MDNSResponderEvent>, MDNSError>
```

The random first-probe delay the RFC asks for is a `Gen`, drawn at the boundary.

---

## RTP

RTP data packets (RFC 3550): a pure codec, sender and framing, plus `RTPSession`, which sends over a
`UDPTransport`. Profile-specific packets (AirPlay's control and sync packets) belong to the protocol
built on top.

```swift
import RTP

// Codec: Convert values, Result with specific errors.
let packet = RTPPacket(payloadType: 96, sequenceNumber: 1, timestamp: 352, ssrc: 0x1234_5678, payload: audio)
RTPCodec.encoder.run(packet)  // Result<[UInt8], RTPEncodingError>
RTPCodec.decoder.run(bytes)   // Result<RTPPacket, RTPDecodingError>

// Sender: a Stateful step; the random start is a Gen run at the boundary.
var rng = SystemRandomNumberGenerator()
let start = RTPSenderState.random(payloadType: 96).run(&rng)
let (first, next) = RTPSender.next(frame, frames: 352).run(start)

// Receiver: wrap-aware comparison.
RTPSerial.isNewer(UInt16(0), than: 65_535)   // true

// TCP: 16-bit length-prefixed frames, fed chunk by chunk.
let (frames, buffer) = RTPFraming.rfc4571.feed(chunk).run(RTPFrameBuffer())

// RTCP: compound datagrams; sender reports from Stateful statistics.
let statistics = RTCPSenderStatistics.count(packet).run(previous).1
RTCPCodec.encoder.run([.senderReport(statistics.senderReport(ssrc: ssrc, at: .since1970(wallClock), rtpTimestamp: mediaTime))])
RTCPCodec.decoder.run(datagram)   // Result<[RTCPPacket], RTCPDecodingError>

// RTCP receiver: loss and jitter per source, as a Stateful fold over received packets.
let seen = RTCPReceiverStatistics.received(packet, arrival: RTCPReceiverStatistics.mediaTime(arrived, clockRate: 44_100))
    .run(statistics).1
let (block, nextInterval) = RTCPReceiverStatistics.reportBlock(ssrc: source, at: now).run(seen)

// UDP: each RTPMedia chunk becomes the next packet; optional pacing at the media clock rate.
RTPSession.send(media, to: receiver, binding: anyPort, start: start, pacing: RTPPacing(clockRate: 44_100))
    .run(RTPWorld(transport: transport, clock: ContinuousClock().eraseToAnyClock()))
    // Publisher<Either<RTPSendDiagnostic, RTPPacket>, RTPSendError>
```

- `RTPPacket` stores only what varies. The version is always 2; the padding bit, extension bit and
  CSRC count follow from `paddingLength`, `headerExtension` and `csrcs`. Lenses and `with(...)`
  come from FP's `@Lenses`.
- The sender moves the sequence number by one and the timestamp by the frames each payload covers,
  wrapping both. `RTPSender.skip(frames:)` moves the timestamp alone, for suppressed silence.
- `RTPFraming.rfc4571`'s length counts the packet; `RTPFraming.inclusiveLength` counts its own two
  octets too, as AirPlay 2's buffered audio does (shairport-sync, `ap2_buffered_audio_processor.c`).

---

## AirPlay

AirPlay's control and timing ports carry Apple's own packets: they look like RTP but are not RTCP.
`AirPlayControlPacket` decodes and encodes them (`Convert` values), from the layouts shairport-sync
reads (Apple publishes no specification):

| Packet | Octet | AirPlay | Purpose |
|---|---|---|---|
| `AirPlaySync` | `0xD4` | 1 | RTP timestamp playing now ↔ NTP time |
| `AirPlayAnchor` | `0xD7` | 2 realtime | RTP timestamp playing now ↔ PTP clock time, and the clock's ID |
| `AirPlayResendRequest` | `0xD5` | 1, 2 | Ask for lost packets again |
| `AirPlayResendResponse` | `0xD6` | 1, 2 | A resent packet |
| `AirPlayTiming` | `0xD2` / `0xD3` | 1 | NTP-style clock request and reply |

```swift
import AirPlay

let sync = AirPlayControlPacket.sync(AirPlaySync(isFirst: true, rtpTimestampLessLatency: playing &- latency, time: .since1970(wallClock), rtpTimestamp: playing))
AirPlayControlCodec.encoder.run(sync).get()  // [UInt8]; the encoder can't fail
AirPlayControlCodec.decoder.run(datagram)    // Result<AirPlayControlPacket, AirPlayControlDecodingError>
```

The AirPlay session itself (RTSP setup, pairing, encryption, sync and resend policy) is still to
come.

---

## Body codecs

The bodies AirPlay's RTSP requests and responses carry, each a pure codec of `Convert` values kept
apart from its model.

**`PropertyList`**: binary property lists (`bplist00`), as in `GET /info` and `SETUP`. `PropertyList`
is a typed, `Sendable` enum (`boolean`, `integer`, `real`, `date`, `data`, `string`, `uid`,
`array`, `dictionary`), unlike Foundation's `Any`. The codec needs no Foundation, encodes
deterministically (sorted keys) and is checked against Foundation's reader and writer.

```swift
import PropertyList

let info = BinaryPropertyListCodec.decoder.run(body)      // Result<PropertyList, PropertyListDecodingError>
let model = try info.get()["model"].flatMap(PropertyList.prism.string.preview)
BinaryPropertyListCodec.encoder.run(.dictionary(["qualifier": .array([.string("txtAirPlay")])]))
```

**`TLV8`**: HomeKit's type-length-value format, as in `/pair-setup` and `/pair-verify`. Values over
255 bytes are split into fragments on the wire and joined again when read. Described once as a
`BinaryCodec` (`TLV8Codec.codec`), so parsing and printing come from the same description.

```swift
import TLV8

TLV8Codec.encoder.run([TLV8Item(type: 0x06, value: [0x01]), TLV8Item(type: 0x00, value: [0x00])])
TLV8Codec.decoder.run(bytes).map { $0.first(ofType: 0x06)?.value }
```

**`SDP`**: session descriptions (RFC 4566), as in `ANNOUNCE`. Lossless: lines the model doesn't
know are kept, so a description encodes back to the same lines.

```swift
import SDP

let description = SDPCodec.decoder.run(announceBody)     // Result<SessionDescription, SDPDecodingError>
try description.get().media.first?.attributes.value(of: "rtpmap")   // "96 AppleLossless"
```

---

## PTP

IEEE 1588-2019 Precision Time Protocol over UDP (ports 319 and 320), the clock AirPlay 2 uses to
play in sync across rooms. A pure codec, the time-transmitter and time-receiver state machines as
`Stateful` steps, and `PTPSession`, which runs them over a `UDPTransport`. Roles use
IEEE 1588g-2022's names (time transmitter / time receiver).

```swift
import PTP

// Codec: one BinaryCodec for both directions, and Convert values built from it.
PTPCodec.decoder.run(datagram)   // Result<PTPMessage, PTPCodecError>
PTPCodec.encoder.run(message)    // Result<[UInt8], PTPCodecError>

// Offset and path delay from the four timestamps of a Sync / Delay_Req exchange.
PTPMaths.measurement(t1: sent, t2: received, t3: requestSent, t4: requestReceived)  // PTPMeasurement

// The other host's clock, as it's measured: a new PTPClock with every measurement.
let identity = PTPPortIdentity(clockIdentity: clockID)  // clockID: PTPPortIdentity.clockIdentity(mac:) of the NIC
PTPSession.clock(PTPTimeReceiverConfiguration(identity: identity))
    .run(PTPWorld(transport: transport, clock: ContinuousClock().eraseToAnyClock()))
    // Publisher<PTPClock, PTPSessionError>

// Or be the clock others follow (AirPlay's SETPEERS gives the peers).
PTPSession.timeTransmitter(PTPTimeTransmitterConfiguration(identity: identity), peers: peers)
    .run(world)   // Publisher<Either<PTPDiagnostic, PTPTimeTransmitterState>, PTPSessionError>
```

- **Two-step only:** the transmitter sends Sync then Follow_Up with the precise send time. The
  receiver uses end-to-end delay (Delay_Req / Delay_Resp) and picks the best transmitter it hears
  by the best-master comparison on Announce data.
- **Timestamps:** arrival times come from the datagram's `receivedAt` when the transport stamps it,
  otherwise from the world's clock. `UDPPosix` gives kernel timestamps, the most accurate option.
- **Ports below 1024** need root or, on Linux, `CAP_NET_BIND_SERVICE`. `PTPNetwork` can move them
  for tests.
- **Left out:** one-step clocks, peer-to-peer delay, hardware timestamping and management messages.

---

## PTP/IP and Sony cameras

ISO 15740 Picture Transfer Protocol over IP (CIPA DC-005), the protocol cameras speak on Wi-Fi and
USB tethering (TCP port 15740). Unrelated to the IEEE 1588 `PTP` target above.

```swift
import PTPIP
import SonyCamera

// Codec: Convert values, Result with specific errors.
PTPIPCodec.decoder.run(bytes)                 // Result<PTPIPPacket, PTPIPDecodingError>
PTPIPCodec.deviceInfoDecoder.run(dataPhase)   // Result<PTPIPDeviceInfo, PTPIPDecodingError>

// A GUID drawn from the world's random numbers; keep it, Sony cameras ask once per GUID.
let ptpip = PTPIPWorld(transport: TCPTransport.nio.run(tcpWorld), entropy: entropy)
PTPIPIdentity.generate(name: "PhotoCulling").run(ptpip)   // Publisher<PTPIPIdentity, Never>

// A Sony session: commands in, events out. Live view streams at the rate of the ticks.
PTPIP.session(
    to: camera.endpoint,
    identity: identity,
    commands: Publisher.sequence([.startLiveView, .captureAndDownload])
        .merge(with: SonyCommand.liveViewTicks(every: .milliseconds(33), clock: clock))
)
.run(ptpip)                             // Publisher<SonyEvent, PTPIPError>

// Cameras on the network and behind USB tethering (Apple, Linux, Android).
SonyDiscovery.discover().run(SonyDiscoveryWorld(
    bonjour: bonjour,
    ptpip: ptpip,
    usbInterfaces: SonyUSBInterface.wired(queue: queue),   // Linux: .wired(every: .seconds(2), clock: clock)
    clock: clock
))                                            // Publisher<SonyDiscoveryEvent, Never>
```

- **Pure core:** `PTPIPSessionMachine` (handshake, transactions, data phases, probes) and
  `SonyDriverMachine` (capture, waiting for the RAW, live view, closing) are `Stateful` steps. The
  Sony driver runs inside the session's fold as a `PTPIPDriver`, so an `objectAdded` event queues
  `GetObjectInfo` and then `GetObject` without any subject or actor.
- **Injected:** sockets (`TCPTransport`), random numbers for GUIDs, the clock for live-view ticks
  and probe timeouts, and the list of wired interfaces.
- **Not yet checked against a camera:** the codecs and flows follow CIPA DC-005, libgphoto2 and
  PhotoCulling's working code, and are tested against fake cameras.

---

## MQTT

MQTT 3.1.1 and 5.0 — client, broker and bridge — split by responsibility:

| Target | What it holds |
|---|---|
| `MQTT` | Role-neutral core: every packet type, every v5 property and reason code (with the per-packet property rules), a codec in both directions, topic matching, `PacketStream`, the `Transport` / `Listener` witnesses, and `ConnectionRuntime`, the effect interpreter every role shares. Pure — no sockets, no clocks. |
| `MQTTClient` | The client protocol as a pure state machine, plus its session. |
| `MQTTBroker` | The broker protocol as a pure state machine, plus its server. |
| `MQTTBridge` | Forwarding between two brokers through two client sessions. |
| `MQTTNWConnection` | `Transport` and `Listener` over Network.framework (Apple). |
| `MQTTNIO` | `Transport` and `Listener` over SwiftNIO TCP, plus a SwiftNIO MQTT-over-WebSocket `Listener` (Apple, Linux, Android). |
| `MQTTWebSocket` | `Transport` over `WebSocketClient` (binary frames, `mqtt` subprotocol). |

Every role is a pure `step: (Input) -> Stateful<State, [RuntimeCommand]>`. Time is an input (clock ticks), so keep-alive, timeouts, reconnect backoff, will delays and session expiry are pure comparisons, and everything is tested by feeding inputs and comparing commands. `ConnectionRuntime` performs the commands; open connections live in its fold, never in global state.

### Packets and codec

One MQTT 5-shaped model serves both versions; the codec decides what each version can carry and fails with a typed error rather than dropping data:

```swift
let publish = Packet.publish(Publish(
    topic: topic,
    payload: Array(#"{"id":1,"method":1001}"#.utf8),
    delivery: .atLeastOnce(identifier),
    retain: false,
    duplicate: false,
    properties: [.contentType("application/json")]
))

publish.encode(for: .v5)        // .success([0x32, …])
publish.encode(for: .v3_1_1)    // .failure(.unsupported(.properties, in: .v3_1_1))
Packet.decode(bytes, for: .v5)  // Result<Packet, MQTTDecodingError>
```

MQTT 5 property lists are checked against the rules of their packet (allowed properties, duplicates, value ranges) in both directions. `PacketStream.feed(chunk)` is a `Stateful` step that reassembles packets from whatever chunks a transport delivers.

### Client

`ClientMachine.step` covers what MQTT 3.1.1 and 5.0 require of a client: the handshake, keep-alive (pinging only when idle, honouring Server Keep Alive), QoS 0/1/2 both ways, **reconnecting with backoff**, **session resumption** (unacknowledged PUBLISH and PUBREL resent in order; subscriptions renewed when the server lost the session), the server's Receive Maximum, Maximum Packet Size, Maximum QoS and feature flags (requests it cannot accept are rejected with a typed reason), topic aliases in both directions, and protocol violations.

```swift
let options = ClientOptions(
    version: .v5,
    clientIdentifier: "ipad",
    cleanStart: true,
    keepAlive: 30,
    will: nil,
    userName: "elegoo",
    password: Array(accessCode.utf8),
    properties: [],
    maximumPacketSize: 1 << 20,
    reconnect: .exponentialBackoff(initial: .seconds(1), maximum: .seconds(30), attempts: nil)
)
let world = ClientWorld(
    transport: Transport.nwConnection(host: "192.168.1.20", port: 1883, parameters: .tcp).run(NWWorld(queue: queue)),
    clock: { .monotonicTicks(every: .milliseconds(250), clock: ContinuousClock()) }
)

let events: Publisher<ClientEvent, ClientError> = MQTTClient.session(options, requests: requests).run(world)
```

Nothing runs until `events` is subscribed; cancelling it closes the connection. Requests made while disconnected are queued.

### Broker

`BrokerMachine.step(policy)` is the server side: authentication and per-topic authorization through an injected `BrokerPolicy`, assigned client identifiers, session takeover, clean and persistent sessions with expiry, wills (with delay), QoS 0/1/2 both ways with session resumption, retained messages (Retain Handling, Retain As Published), No Local, Subscription Identifiers, shared subscriptions (round robin), overlapping subscriptions delivered once at the highest QoS, client topic aliases, Receive Maximum and Maximum Packet Size on both sides, Maximum QoS, Message Expiry, and keep-alive at 1.5×.

```swift
let clock: @Sendable () -> Publisher<Duration, Never> = { .monotonicTicks(every: .milliseconds(250), clock: ContinuousClock()) }

// Bind (an effect that reports the port), then serve on the bound listener.
let broker: Publisher<BrokerEvent, BrokerError> = Listener.nio(host: "0.0.0.0", port: 1883, tls: nil)
    .run(NIOWorld(group: group))
    .mapError(BrokerError.listener)
    .flatMap { bound in
        MQTTBroker.serve(BrokerOptions(), policy: .open, publications: .empty())
            .run(BrokerWorld(listener: bound.listener, clock: clock))
    }
```

Listeners: `Listener.nio(host:port:tls:)`, `Listener.nioWebSocket(host:port:path:maximumMessageSize:tls:)` and `Listener.nwListener(port:parameters:)`. Each binds when subscribed and reports the port actually bound. `Listener.merge` accepts from several at once.

**Enhanced authentication (MQTT 5 AUTH).** `BrokerPolicy.challenge` is a pure function deciding each step of an exchange — accept (with data), continue (with a challenge), or refuse — for CONNECT and for re-authentication:

```swift
let policy = BrokerPolicy(
    authenticate: { _ in .success },
    mayPublish: { _, _ in true },
    maySubscribe: { _, _ in true },
    challenge: { client, method, data, round in
        switch (method, round) {
        case ("SCRAM-SHA-256", 0): .continue(data: serverFirstMessage(client, data))
        case ("SCRAM-SHA-256", 1): verify(client, data) ? .accept(data: serverFinal) : .refuse(.notAuthorized)
        default: .refuse(.badAuthenticationMethod)
        }
    }
)
```

### Bridge

`MQTTBridge.run(rules:local:remote:)` connects to two brokers (any brokers) and forwards messages by mosquitto-style rules — filter, direction, QoS, local and remote prefixes. Loops are prevented with No Local on MQTT 5 and by dropping its own echoes on 3.1.1; each side reconnects by its own `ClientOptions`.

```swift
let rule = BridgeRule(filter: printerTopics, direction: .outbound, qos: .atLeastOnce, localPrefix: "", remotePrefix: "home/")
let bridge = MQTTBridge.run(rules: [rule], local: localOptions, remote: remoteOptions)
    .run(BridgeWorld(local: localWorld, remote: remoteWorld))
```

### Transports and listeners

Each is built from a `Reader` over its world, so the effects (event loop group, dispatch queue, random generator) are supplied at the application's boundary:

| | Opens connections | Accepts connections | World |
|---|---|---|---|
| Network.framework | `Transport.nwConnection(host:port:parameters:)` (TLS with `.tls`) | `Listener.nwListener(port:parameters:)` | `NWWorld(queue:)` |
| SwiftNIO TCP | `Transport.nio(host:port:tls:)` | `Listener.nio(host:port:tls:)` | `NIOWorld(group:)` |
| WebSocket | `Transport.webSocket(url:session:)`, `Transport.webSocket { WebSocketConnection.nio(…).run(world) }` | `Listener.nioWebSocket(host:port:path:maximumMessageSize:tls:)` | `WebSocketNIOWorld` / `NIOWorld` |
| In process | `InMemoryLink.make().transport` | `InMemoryLink.make().listener` | — |

TLS on SwiftNIO uses swift-nio-ssl's `TLSConfiguration`:

```swift
let secure = Transport.nio(host: "broker.example.com", port: 8883, tls: .makeClientConfiguration()).run(NIOWorld(group: group))
let secureWebSocket = Transport.webSocket {
    WebSocketConnection
        .nio(host: "broker.example.com", port: 443, path: "/mqtt", protocols: ["mqtt"], maximumMessageSize: 1 << 20,
             tls: .makeClientConfiguration())
        .run(WebSocketNIOWorld(group: group, random: SystemRandomNumberGenerator()))
}
```

Both are tested end to end (client ↔ `MQTTBroker` over TLS and over `wss://`, plus rejection of an untrusted certificate).

`InMemoryLink` joins a transport and a listener without a socket: run a client or a bridge in the same process as an `MQTTBroker` by merging `link.listener` into the broker's listeners.

**Redirects.** When a server answers with *Use another server* or *Server moved* and a Server Reference, the client reconnects there through `ClientWorld.redirect`, which maps the reference to a transport (`nil` declines). *Moved* is remembered for later reconnects; *use another server* applies to the next connection.

`Transport` and `Listener` are plain structs of effects, so tests use in-memory ones.

## Design principles

Every package follows the same functional conventions via [`FP`](https://github.com/luizmb/FP):

- **`Reader`** for dependency injection: entry points are static functions on a typealias of what they return (`Bonjour.browse`, `Multipeer.advertise`, `HTTPServer.start`, `HTMLTemplate.render`), and the world they read holds every effect (sockets, clocks, randomness, queues). No stored globals.
- **`Result`** instead of `throws` at all public API boundaries. Errors are values with specific types.
- **`Publisher`** (ReactiveConcurrency — cold, lazy, composable) for all async work. No Combine.
- **Pure protocols:** each protocol is a codec plus `Stateful` state machine steps; the socket and timer adapters are the only effects, so the protocol logic is tested without a network.
- **Codecs apart from the model:** message types are plain data; their `Convert` values and codecs live in a `…Codec` namespace.
- **Alternative (`<|>`)** for router composition — tries left then right (only 404 falls through), identity is `Router.empty`.
- **No crashing operations** — no force-unwrap, no `fatalError`, no `try!`. All failure paths return `Result` or publisher errors.
