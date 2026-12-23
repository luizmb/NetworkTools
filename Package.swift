// swift-tools-version: 6.3
import PackageDescription

// ReactiveConcurrency products. `rc` = the Publisher runtime (for DeferredStream→Publisher targets);
// `rcFull` adds the transformer + operator products for targets that build `Reader<Env, Publisher>`
// pipelines (`ReaderTPublisher`), i.e. NetworkClient / NetworkServer.
let rc: [Target.Dependency] = [
    .product(name: "ReactiveConcurrency", package: "ReactiveConcurrency"),
]
let rcFull: [Target.Dependency] = rc + [
    .product(name: "ReactiveConcurrencyTransformers", package: "ReactiveConcurrency"),
    .product(name: "ReactiveConcurrencyOperators", package: "ReactiveConcurrency"),
]

// Where swift-nio's `NIOPosix` runs: every Posix platform (Apple, Linux, Android). Windows is the
// only exclusion, so NIO-backed targets compile to empty there (sources are `#if canImport(NIOPosix)`).
let nioPlatforms: [Platform] = [.macOS, .iOS, .tvOS, .watchOS, .visionOS, .linux, .android]

let package = Package(
    name: "NetworkTools",
    platforms: [
        .macOS(.v14),
        .iOS(.v17),
        .tvOS(.v17),
        .watchOS(.v10),
    ],
    products: [
        .library(name: "Core", targets: ["Core"]),
        .library(name: "HTMLTemplating", targets: ["HTMLTemplating"]),
        .library(name: "Multipeer", targets: ["Multipeer"]),
        .library(name: "NetworkClient", targets: ["NetworkClient"]),
        .library(name: "NetworkServer", targets: ["NetworkServer"]),
        .library(name: "SSE", targets: ["SSE"]),
        .library(name: "WebSocketClient", targets: ["WebSocketClient"]),
        .library(name: "WebSocketClientNIO", targets: ["WebSocketClientNIO"]),
        .library(name: "BonjourService", targets: ["BonjourService"]),
        .library(name: "MDNS", targets: ["MDNS"]),
        .library(name: "UDP", targets: ["UDP"]),
        .library(name: "UDPNIO", targets: ["UDPNIO"]),
        .library(name: "UDPPosix", targets: ["UDPPosix"]),
        .library(name: "TCP", targets: ["TCP"]),
        .library(name: "TCPNIO", targets: ["TCPNIO"]),
        .library(name: "RTSP", targets: ["RTSP"]),
        .library(name: "EncryptedStream", targets: ["EncryptedStream"]),
        .library(name: "RTP", targets: ["RTP"]),
        .library(name: "AirPlay", targets: ["AirPlay"]),
        .library(name: "TLV8", targets: ["TLV8"]),
        .library(name: "SDP", targets: ["SDP"]),
        .library(name: "PropertyList", targets: ["PropertyList"]),
        .library(name: "PTP", targets: ["PTP"]),
        .library(name: "PTPIP", targets: ["PTPIP"]),
        .library(name: "SonyCamera", targets: ["SonyCamera"]),
        .library(name: "HTTPRouting", targets: ["HTTPRouting"]),
        .library(name: "MQTT", targets: ["MQTT"]),
        .library(name: "MQTTClient", targets: ["MQTTClient"]),
        .library(name: "MQTTBroker", targets: ["MQTTBroker"]),
        .library(name: "MQTTBridge", targets: ["MQTTBridge"]),
        .library(name: "MQTTNWConnection", targets: ["MQTTNWConnection"]),
        .library(name: "MQTTNIO", targets: ["MQTTNIO"]),
        .library(name: "MQTTWebSocket", targets: ["MQTTWebSocket"]),
    ],
    dependencies: [
        .package(url: "https://github.com/luizmb/FP.git", from: "4.1.0"),
        .package(url: "https://github.com/luizmb/ReactiveConcurrency.git", from: "3.0.0"),
        .package(url: "https://github.com/luizmb/Hourglass.git", from: "1.1.0"),
        .package(url: "https://github.com/apple/swift-nio.git", from: "2.65.0"),
        .package(url: "https://github.com/apple/swift-nio-ssl.git", from: "2.37.0"),
        .package(url: "https://github.com/swiftlang/swift-docc-plugin", from: "1.4.0"),
    ],
    targets: [
        .target(
            name: "Core",
            dependencies: [
                .product(name: "FP", package: "FP"),
            ]
        ),
        .target(
            name: "HTMLTemplating",
            dependencies: [
                .product(name: "FP", package: "FP"),
            ]
        ),
        .target(
            name: "Multipeer",
            dependencies: [
                .product(name: "FP", package: "FP"),
            ] + rc
        ),
        .target(
            name: "NetworkClient",
            dependencies: [
                "Core",
                .product(name: "FP", package: "FP"),
            ] + rcFull
        ),
        // NetworkServer is built on swift-nio (NIOPosix): Posix-only, so gated out of Windows (see nioPlatforms).
        // Server-Sent Events: a pure message codec, for servers and clients alike.
        .target(
            name: "SSE",
            dependencies: [
                "Core",
                .product(name: "FP", package: "FP"),
                .product(name: "FPMacros", package: "FP"),
            ]
        ),
        .target(
            name: "NetworkServer",
            dependencies: [
                "Core",
                "HTTPRouting",
                "SSE",
                "WebSocketClient",
                .product(name: "FP", package: "FP"),
                .product(name: "NIOCore", package: "swift-nio", condition: .when(platforms: nioPlatforms)),
                .product(name: "NIOPosix", package: "swift-nio", condition: .when(platforms: nioPlatforms)),
                .product(name: "NIOHTTP1", package: "swift-nio", condition: .when(platforms: nioPlatforms)),
                .product(name: "NIOWebSocket", package: "swift-nio", condition: .when(platforms: nioPlatforms)),
            ] + rcFull
        ),
        .target(
            name: "WebSocketClient",
            dependencies: [
                "Core",
                .product(name: "FP", package: "FP"),
            ] + rc
        ),
        // SwiftNIO WebSocket client: a WebSocketConnection factory for every NIO platform.
        .target(
            name: "WebSocketClientNIO",
            dependencies: [
                "WebSocketClient",
                .product(name: "FP", package: "FP"),
                .product(name: "NIOCore", package: "swift-nio", condition: .when(platforms: nioPlatforms)),
                .product(name: "NIOPosix", package: "swift-nio", condition: .when(platforms: nioPlatforms)),
                .product(name: "NIOHTTP1", package: "swift-nio", condition: .when(platforms: nioPlatforms)),
                .product(name: "NIOWebSocket", package: "swift-nio", condition: .when(platforms: nioPlatforms)),
                .product(name: "NIOSSL", package: "swift-nio-ssl", condition: .when(platforms: nioPlatforms)),
            ] + rc
        ),
        // Apple platforms browse, resolve and advertise with Network.framework / NetService; Linux and
        // Android use the pure Swift mDNS querier and responder over SwiftNIO UDP, and a SwiftNIO TCP listener.
        .target(
            name: "BonjourService",
            dependencies: [
                "Core",
                .target(name: "MDNS", condition: .when(platforms: [.linux, .android])),
                .target(name: "UDPNIO", condition: .when(platforms: [.linux, .android])),
                .target(name: "TCP", condition: .when(platforms: [.linux, .android])),
                .target(name: "TCPNIO", condition: .when(platforms: [.linux, .android])),
                .product(name: "NIOCore", package: "swift-nio", condition: .when(platforms: [.linux, .android])),
                .product(name: "Hourglass", package: "Hourglass", condition: .when(platforms: [.linux, .android])),
                .product(name: "FP", package: "FP"),
            ] + rc
        ),
        // Protocol-neutral UDP: datagrams, bind/multicast options and a socket value (no socket library).
        .target(
            name: "UDP",
            dependencies: [
                .product(name: "FP", package: "FP"),
            ] + rc
        ),
        // SwiftNIO UDP transport: same gating as NetworkServer (see nioPlatforms).
        .target(
            name: "UDPNIO",
            dependencies: [
                "UDP",
                .product(name: "FP", package: "FP"),
                .product(name: "Hourglass", package: "Hourglass"),
                .product(name: "NIOCore", package: "swift-nio", condition: .when(platforms: nioPlatforms)),
                .product(name: "NIOPosix", package: "swift-nio", condition: .when(platforms: nioPlatforms)),
            ] + rc
        ),
        // The recvmsg/CMSG calls Swift can't express, for UDPPosix (compiles to nothing on Windows).
        .target(name: "CUDPPosix"),
        // POSIX UDP transport with kernel receive timestamps (Apple, Linux, Android; empty on Windows).
        .target(
            name: "UDPPosix",
            dependencies: [
                "CUDPPosix",
                "UDP",
                .product(name: "FP", package: "FP"),
                .product(name: "Hourglass", package: "Hourglass"),
            ] + rc
        ),
        // Protocol-neutral TCP: endpoints and a connection value (no socket library).
        .target(
            name: "TCP",
            dependencies: [
                .product(name: "FP", package: "FP"),
            ] + rc
        ),
        // SwiftNIO TCP transport: same gating as UDPNIO.
        .target(
            name: "TCPNIO",
            dependencies: [
                "TCP",
                .product(name: "FP", package: "FP"),
                .product(name: "NIOCore", package: "swift-nio", condition: .when(platforms: nioPlatforms)),
                .product(name: "NIOPosix", package: "swift-nio", condition: .when(platforms: nioPlatforms)),
            ] + rc
        ),
        // RTSP (RFC 2326) client: pure message codec and session machine, run over any TCPTransport.
        .target(
            name: "RTSP",
            dependencies: [
                "Core",
                "TCP",
                .product(name: "FP", package: "FP"),
                .product(name: "FPMacros", package: "FP"),
            ] + rcFull
        ),
        // HomeKit encrypted-stream framing (ChaCha20-Poly1305, injected) over any TCPConnection.
        .target(
            name: "EncryptedStream",
            dependencies: [
                "TCP",
                .product(name: "FP", package: "FP"),
                .product(name: "FPMacros", package: "FP"),
            ]
        ),
        // mDNS / DNS-SD: pure DNS codec and querier state machine, run over any UDPTransport.
        .target(
            name: "MDNS",
            dependencies: [
                "Core",
                "UDP",
                .product(name: "FP", package: "FP"),
                .product(name: "FPMacros", package: "FP"),
                .product(name: "Hourglass", package: "Hourglass"),
            ] + rcFull
        ),
        // TLV8 (HomeKit type-length-value, used by AirPlay 2 pairing): pure codec.
        .target(
            name: "TLV8",
            dependencies: [
                "Core",
                .product(name: "FP", package: "FP"),
                .product(name: "FPMacros", package: "FP"),
            ]
        ),
        // Property lists: a typed value and a pure binary plist (bplist00) codec.
        .target(
            name: "PropertyList",
            dependencies: [
                "Core",
                .product(name: "FP", package: "FP"),
                .product(name: "FPMacros", package: "FP"),
            ]
        ),
        // SDP (RFC 4566) session descriptions: pure, lossless text codec.
        .target(
            name: "SDP",
            dependencies: [
                "Core",
                .product(name: "FP", package: "FP"),
                .product(name: "FPMacros", package: "FP"),
            ]
        ),
        // RTP (RFC 3550): pure packet model and codec, sender sequencing, stream framing (RFC 4571).
        .target(
            name: "RTP",
            dependencies: [
                "Core",
                "UDP",
                .product(name: "FP", package: "FP"),
                .product(name: "FPMacros", package: "FP"),
                .product(name: "Hourglass", package: "Hourglass"),
            ] + rc
        ),
        // AirPlay 1 and 2 control packets (sync, anchor, resend, timing) on top of RTP.
        .target(
            name: "AirPlay",
            dependencies: [
                "Core",
                "RTP",
                .product(name: "FP", package: "FP"),
                .product(name: "FPMacros", package: "FP"),
            ]
        ),
        // IEEE 1588 Precision Time Protocol (v2): message codec, clock comparison, master state machine, UDP session.
        .target(
            name: "PTP",
            dependencies: [
                "Core",
                "UDP",
                .product(name: "FP", package: "FP"),
                .product(name: "FPMacros", package: "FP"),
                .product(name: "Hourglass", package: "Hourglass"),
            ] + rc
        ),
        // ISO 15740 Picture Transfer Protocol over IP (CIPA DC-005): packet and dataset codecs, session
        // state machine, TCP runtime. Cameras, not clocks: unrelated to the IEEE 1588 `PTP` target.
        .target(
            name: "PTPIP",
            dependencies: [
                "Core",
                "TCP",
                .product(name: "FP", package: "FP"),
                .product(name: "FPMacros", package: "FP"),
            ] + rc
        ),
        // Sony cameras over PTP/IP: vendor codes and operations, a pure driver for capture and live view,
        // and discovery (Bonjour plus USB tethering) on Apple, Linux and Android.
        .target(
            name: "SonyCamera",
            dependencies: [
                "Core",
                "PTPIP",
                "TCP",
                "BonjourService",
                .product(name: "FP", package: "FP"),
                .product(name: "FPMacros", package: "FP"),
                .product(name: "Hourglass", package: "Hourglass"),
                .product(name: "NIOCore", package: "swift-nio", condition: .when(platforms: [.linux, .android])),
            ] + rc
        ),
        .target(
            name: "HTTPRouting",
            dependencies: [
                .product(name: "FP", package: "FP"),
            ]
        ),
        .testTarget(
            name: "HTTPRoutingTests",
            dependencies: [
                "HTTPRouting",
                .product(name: "FP", package: "FP"),
                .product(name: "FPMacros", package: "FP"),
            ]
        ),
        .target(
            name: "MQTT",
            dependencies: [
                "Core",
                .product(name: "FP", package: "FP"),
                .product(name: "FPMacros", package: "FP"),
            ] + rc
        ),
        .target(
            name: "MQTTClient",
            dependencies: [
                "MQTT",
                .product(name: "FP", package: "FP"),
            ] + rc
        ),
        .target(
            name: "MQTTBroker",
            dependencies: [
                "MQTT",
                .product(name: "FP", package: "FP"),
            ] + rc
        ),
        .target(
            name: "MQTTBridge",
            dependencies: [
                "MQTT",
                "MQTTClient",
                .product(name: "FP", package: "FP"),
            ] + rc
        ),
        // Network.framework transport: Apple platforms only (sources are `#if canImport(Network)`).
        .target(
            name: "MQTTNWConnection",
            dependencies: [
                "MQTT",
                .product(name: "FP", package: "FP"),
            ] + rc
        ),
        // SwiftNIO transport: same gating as NetworkServer (see nioPlatforms).
        .target(
            name: "MQTTNIO",
            dependencies: [
                "MQTT",
                .product(name: "FP", package: "FP"),
                .product(name: "NIOCore", package: "swift-nio", condition: .when(platforms: nioPlatforms)),
                .product(name: "NIOPosix", package: "swift-nio", condition: .when(platforms: nioPlatforms)),
                .product(name: "NIOHTTP1", package: "swift-nio", condition: .when(platforms: nioPlatforms)),
                .product(name: "NIOWebSocket", package: "swift-nio", condition: .when(platforms: nioPlatforms)),
                .product(name: "NIOSSL", package: "swift-nio-ssl", condition: .when(platforms: nioPlatforms)),
            ] + rc
        ),
        .target(
            name: "MQTTWebSocket",
            dependencies: [
                "MQTT",
                "WebSocketClient",
                .product(name: "FP", package: "FP"),
            ] + rc
        ),
        .testTarget(
            name: "CoreTests",
            dependencies: [
                "Core",
                .product(name: "FP", package: "FP"),
            ]
        ),
        .testTarget(
            name: "MQTTTests",
            dependencies: [
                "Core",
                "MQTT",
                .product(name: "FP", package: "FP"),
            ] + rc
        ),
        .testTarget(
            name: "MQTTBrokerTests",
            dependencies: [
                "MQTT",
                "MQTTBroker",
                .product(name: "FP", package: "FP"),
            ] + rc
        ),
        .testTarget(
            name: "MQTTBridgeTests",
            dependencies: [
                "MQTT",
                "MQTTBridge",
                "MQTTClient",
                .product(name: "FP", package: "FP"),
            ] + rc
        ),
        .testTarget(
            name: "MQTTClientTests",
            dependencies: [
                "MQTT",
                "MQTTClient",
                .product(name: "FP", package: "FP"),
            ] + rc
        ),
        .testTarget(
            name: "MQTTTransportTests",
            dependencies: [
                "MQTT",
                "MQTTBridge",
                "MQTTBroker",
                "MQTTClient",
                "MQTTNIO",
                "MQTTNWConnection",
                "MQTTWebSocket",
                "WebSocketClient",
                "WebSocketClientNIO",
                .product(name: "FP", package: "FP"),
                .product(name: "NIOCore", package: "swift-nio", condition: .when(platforms: nioPlatforms)),
                .product(name: "NIOPosix", package: "swift-nio", condition: .when(platforms: nioPlatforms)),
                .product(name: "NIOHTTP1", package: "swift-nio", condition: .when(platforms: nioPlatforms)),
                .product(name: "NIOWebSocket", package: "swift-nio", condition: .when(platforms: nioPlatforms)),
                .product(name: "NIOSSL", package: "swift-nio-ssl", condition: .when(platforms: nioPlatforms)),
            ] + rc
        ),
        .testTarget(
            name: "MDNSTests",
            dependencies: [
                "Core",
                "MDNS",
                "UDP",
                .product(name: "FP", package: "FP"),
                .product(name: "Hourglass", package: "Hourglass"),
            ] + rcFull
        ),
        .testTarget(
            name: "PropertyListTests",
            dependencies: [
                "Core",
                "PropertyList",
                .product(name: "FP", package: "FP"),
            ]
        ),
        .testTarget(
            name: "SDPTests",
            dependencies: [
                "Core",
                "SDP",
                .product(name: "FP", package: "FP"),
            ]
        ),
        .testTarget(
            name: "TLV8Tests",
            dependencies: [
                "Core",
                "TLV8",
                .product(name: "FP", package: "FP"),
            ]
        ),
        .testTarget(
            name: "AirPlayTests",
            dependencies: [
                "AirPlay",
                "Core",
                "RTP",
                .product(name: "FP", package: "FP"),
            ]
        ),
        .testTarget(
            name: "PTPTests",
            dependencies: [
                "Core",
                "PTP",
                "UDP",
                .product(name: "FP", package: "FP"),
                .product(name: "Hourglass", package: "Hourglass"),
            ] + rc
        ),
        .testTarget(
            name: "PTPIPTests",
            dependencies: [
                "Core",
                "PTPIP",
                "TCP",
                .product(name: "FP", package: "FP"),
            ] + rc
        ),
        .testTarget(
            name: "SonyCameraTests",
            dependencies: [
                "BonjourService",
                "Core",
                "PTPIP",
                "SonyCamera",
                "TCP",
                .target(name: "MDNS", condition: .when(platforms: [.linux, .android])),
                .target(name: "UDP", condition: .when(platforms: [.linux, .android])),
                .product(name: "FP", package: "FP"),
                .product(name: "Hourglass", package: "Hourglass"),
            ] + rc
        ),
        .testTarget(
            name: "RTPTests",
            dependencies: [
                "Core",
                "RTP",
                "UDP",
                .product(name: "FP", package: "FP"),
                .product(name: "Hourglass", package: "Hourglass"),
            ] + rc
        ),
        .testTarget(
            name: "UDPPosixTests",
            dependencies: [
                "UDP",
                "UDPPosix",
                .product(name: "FP", package: "FP"),
            ] + rc
        ),
        .testTarget(
            name: "EncryptedStreamTests",
            dependencies: [
                "EncryptedStream",
                "TCP",
                .product(name: "FP", package: "FP"),
            ]
        ),
        .testTarget(
            name: "RTSPTests",
            dependencies: [
                "Core",
                "RTSP",
                "TCP",
                .product(name: "FP", package: "FP"),
            ] + rcFull
        ),
        .testTarget(
            name: "BonjourServiceTests",
            dependencies: [
                "BonjourService",
                .target(name: "MDNS", condition: .when(platforms: [.linux, .android])),
                .target(name: "TCP", condition: .when(platforms: [.linux, .android])),
                .target(name: "UDP", condition: .when(platforms: [.linux, .android])),
                .product(name: "Hourglass", package: "Hourglass"),
                .product(name: "FP", package: "FP"),
            ] + rc
        ),
        .testTarget(
            name: "TCPNIOTests",
            dependencies: [
                "TCP",
                "TCPNIO",
                .product(name: "FP", package: "FP"),
                .product(name: "NIOCore", package: "swift-nio", condition: .when(platforms: nioPlatforms)),
                .product(name: "NIOPosix", package: "swift-nio", condition: .when(platforms: nioPlatforms)),
            ] + rc
        ),
        .testTarget(
            name: "UDPNIOTests",
            dependencies: [
                "UDP",
                "UDPNIO",
                .product(name: "FP", package: "FP"),
                .product(name: "Hourglass", package: "Hourglass"),
                .product(name: "NIOPosix", package: "swift-nio", condition: .when(platforms: nioPlatforms)),
            ] + rc
        ),
        .testTarget(
            name: "HTMLTemplatingTests",
            dependencies: [
                "HTMLTemplating",
                .product(name: "FP", package: "FP"),
            ]
        ),
        .testTarget(
            name: "MultipeerTests",
            dependencies: [
                "Multipeer",
                .product(name: "FP", package: "FP"),
            ] + rc
        ),
        .testTarget(
            name: "NetworkClientTests",
            dependencies: [
                "Core",
                "NetworkClient",
                .product(name: "FP", package: "FP"),
            ] + rcFull
        ),
        .testTarget(
            name: "SSETests",
            dependencies: [
                "Core",
                "SSE",
                .product(name: "FP", package: "FP"),
            ]
        ),
        .testTarget(
            name: "NetworkServerTests",
            dependencies: [
                "Core",
                "NetworkServer",
                "SSE",
                "WebSocketClient",
                "WebSocketClientNIO",
                .product(name: "FP", package: "FP"),
                .product(name: "NIOHTTP1", package: "swift-nio", condition: .when(platforms: nioPlatforms)),
                .product(name: "NIOCore", package: "swift-nio", condition: .when(platforms: nioPlatforms)),
                .product(name: "NIOPosix", package: "swift-nio", condition: .when(platforms: nioPlatforms)),
            ] + rcFull
        ),
    ]
)
