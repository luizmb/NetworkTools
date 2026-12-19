// SPDX-License-Identifier: Apache-2.0

#if !canImport(Network) && canImport(MDNS) && canImport(UDPNIO)
@testable import BonjourService
import Foundation
import FP
import Hourglass
import MDNS
import ReactiveConcurrency
import TCP
import Testing
import UDP

/// An in-memory mDNS link: records what the responder sends, and lets the test answer it.
/// Test double shared between the session's tasks and the test; state is guarded by `lock`.
private final class Link: @unchecked Sendable {
    private let lock = NSLock()
    private var datagrams: [Datagram] = []
    private var listenerCancelled = false

    var sent: [DNSMessage] { lock.withLock { datagrams.compactMap { try? DNSCodec.decoder.run($0.payload).get() } } }
    var closedListener: Bool { lock.withLock { listenerCancelled } }

    var transport: UDPTransport {
        UDPTransport { binding in
            .just(UDPSocket(
                localPort: binding.port,
                receive: Publisher { continuation async throws(UDPError) in await continuation.suspendUntilCancelled() },
                send: { datagram in
                    self.lock.withLock { self.datagrams.append(datagram) }
                    return .just(())
                },
                close: { .just(()) }
            ))
        }
    }

    /// Binds "port 7000" and accepts one client, then waits until the listener is cancelled.
    var listener: TCPListener {
        TCPListener { _ in
            Publisher { continuation async throws(TCPError) in
                continuation.yield(TCPListening(
                    port: 7_000,
                    accepted: .just(TCPAccepted(connection: client, remote: TCPEndpoint(host: "10.0.0.9", port: 50_000)))
                ))
                await continuation.suspendUntilCancelled()
                self.lock.withLock { self.listenerCancelled = true }
            }
        }
    }
}

private let client = TCPConnection(receive: .empty(), send: { _ in .just(()) }, close: { .just(()) })

private let fast = MDNSResponderConfiguration(
    probeInterval: .milliseconds(10),
    announceInterval: .milliseconds(10),
    tick: .milliseconds(2)
)

private func label(_ event: BonjourListenEvent) -> String {
    switch event {
    case let .ready(port): "ready \(port ?? 0)"
    case .newConnection: "connection"
    case let .registered(name): "registered \(name)"
    case .unregistered: "unregistered"
    }
}

@Suite struct MDNSListenerStreamTests {
    @Test func listensAdvertisesAndWithdrawsOnStop() async {
        let link = Link()
        let (stopSignal, stop) = AsyncStream<Void>.makeStream()
        let world = BonjourWorld(
            mdns: MDNSWorld(transport: link.transport, clock: ContinuousClock().eraseToAnyClock()),
            listener: link.listener,
            host: .just(BonjourHost(name: "pi", addresses: [[10, 0, 0, 5]])),
            entropy: .just(AnyRandomNumberGenerator(SplitMix64(seed: 1)))
        )

        let labels = await bonjourListenerStream(
            serviceType: "_myapp._tcp",
            serviceName: "Kitchen",
            txt: ["v": "1"],
            until: Publisher { continuation in
                for await _ in stopSignal {
                    continuation.yield(())
                    continuation.finish()
                    return
                }
            },
            configuration: fast
        )
        .runReader(world)
        .handleEvents(receiveOutput: { if case .registered = $0 { stop.yield(()) } })
        .map(label)
        .collect()
        .firstResultTask()
        .run()

        let events = (try? labels?.get()) ?? []
        #expect(events.first == "ready 7000")
        #expect(events.contains("connection"))
        #expect(events.suffix(2) == ["registered Kitchen", "unregistered"])

        let service = DNSName("Kitchen._myapp._tcp.local")
        let records = link.sent.filter(\.isResponse).flatMap(\.answers)
        let location = DNSServiceLocation(priority: 0, weight: 0, port: 7_000, target: DNSName("pi.local"))
        #expect(records.contains { $0.name == service && $0.data == .srv(location) })
        #expect(records.contains { $0.name == service && $0.data == .txt([Array("v=1".utf8)]) })
        #expect(link.sent.last.map { $0.answers.allSatisfy { $0.ttl == 0 } } == true)
        #expect(link.closedListener)
    }

    @Test func aHostNameKeepsItsFirstLabel() {
        #expect(hostLabel("raspberrypi.local") == "raspberrypi")
        #expect(hostLabel("pi") == "pi")
    }
}
#endif
