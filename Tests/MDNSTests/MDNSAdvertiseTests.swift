// SPDX-License-Identifier: Apache-2.0

import Foundation
import FP
import Hourglass
import MDNS
import ReactiveConcurrency
import Testing
import UDP

/// An in-memory link: records what the session sends, and lets the test deliver datagrams to it.
/// Test double shared between the session's tasks and the test; state is guarded by `lock`.
private final class Link: @unchecked Sendable {
    private let lock = NSLock()
    private var datagrams: [Datagram] = []
    private let (incoming, deliver) = AsyncStream<Datagram>.makeStream()

    var sent: [DNSMessage] { lock.withLock { datagrams.compactMap { try? DNSCodec.decoder.run($0.payload).get() } } }
    var destinations: [UDPEndpoint] { lock.withLock { datagrams.map(\.remote) } }

    func receive(_ message: DNSMessage, from sender: UDPEndpoint) {
        deliver.yield(Datagram(remote: sender, payload: (try? DNSCodec.encoder.run(message).get()) ?? []))
    }

    var transport: UDPTransport {
        UDPTransport { binding in
            .just(UDPSocket(
                localPort: binding.port,
                receive: Publisher { continuation async throws(UDPError) in
                    for await datagram in self.incoming {
                        continuation.yield(datagram)
                    }
                },
                send: { datagram in
                    self.lock.withLock { self.datagrams.append(datagram) }
                    return .just(())
                },
                close: { .just(()) }
            ))
        }
    }
}

private let fast = MDNSResponderConfiguration(
    probeInterval: .milliseconds(10),
    announceInterval: .milliseconds(10),
    tick: .milliseconds(2)
)

@Suite struct MDNSAdvertiseTests {
    @Test func claimsAnswersAndSaysGoodbye() async {
        let link = Link()
        let (stopSignal, stop) = AsyncStream<Void>.makeStream()
        let service = MDNSAdvertisedService(instance: "Kitchen", type: DNSName("_raop._tcp.local"), port: 7_000)
        let advertisement = MDNSAdvertisement(host: "pi", addresses: [[10, 0, 0, 5]], services: [service])
        let browser = UDPEndpoint(host: "10.0.0.9", port: 5_353)

        let events = await MDNS.advertise(advertisement, configuration: fast, until: Publisher { continuation in
            for await _ in stopSignal {
                continuation.yield(())
                continuation.finish()
                return
            }
        })
        .runReader(MDNSWorld(transport: link.transport, clock: ContinuousClock().eraseToAnyClock()))
        .compactMap { $0.right }
        .handleEvents(receiveOutput: { event in
            switch event {
            case .established:
                link.receive(DNSMessage.query([DNSQuestion(name: service.type, type: .ptr)]), from: browser)
            case .answered:
                stop.yield(())
            default:
                break
            }
        })
        .collect()
        .firstResultTask()
        .run()

        let names = [DNSName("pi.local"), service.name]
        #expect(events == .success([
            .probing(names),
            .established(advertisement),
            .answered([DNSQuestion(name: service.type, type: .ptr)], to: browser),
            .stopped,
        ]))
        let kinds = link.sent.map { message in
            message.isResponse ? (message.answers.allSatisfy { $0.ttl == 0 } ? "goodbye" : "response") : "probe"
        }
        #expect(kinds == ["probe", "probe", "probe", "response", "response", "response", "goodbye"])
        #expect(link.destinations.allSatisfy { $0 == MDNS.group })
    }
}
