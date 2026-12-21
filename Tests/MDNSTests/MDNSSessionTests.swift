// SPDX-License-Identifier: Apache-2.0

// nil TXT (no record) is semantically distinct from [:] (empty record).
// swiftlint:disable discouraged_optional_collection
import Foundation
import FP
import Hourglass
import MDNS
import ReactiveConcurrency
import Testing
import UDP

private let responderEndpoint = UDPEndpoint(host: "192.168.1.20", port: 5_353)
private let junk = Datagram(remote: responderEndpoint, payload: [0x00, 0x01])
private let ptrQuery = DNSMessage.query([DNSQuestion(name: airplay, type: .ptr)])

// An in-memory mDNS responder: every query multicast through it is answered with `reply`.
// Optionally it first sends a datagram that is not DNS, or fails every send.
// Test double shared between the session's send and receive tasks; all state is guarded by `lock`.
private final class FakeResponder: @unchecked Sendable {
    private let lock = NSLock()
    private var datagrams: [Datagram] = []
    private let reply: [UInt8]?
    private let junkFirst: Bool
    private let sendsFail: Bool
    private let (queries, sink) = AsyncStream<Datagram>.makeStream()

    init(reply: [UInt8]?, junkFirst: Bool = false, sendsFail: Bool = false) {
        self.reply = reply
        self.junkFirst = junkFirst
        self.sendsFail = sendsFail
    }

    var sent: [Datagram] { lock.withLock { datagrams } }

    var transport: UDPTransport {
        UDPTransport { binding in
            .just(UDPSocket(
                localPort: binding.port,
                receive: Publisher { continuation async throws(UDPError) in
                    if self.junkFirst { continuation.yield(junk) }
                    for await _ in self.queries {
                        if let reply = self.reply { continuation.yield(Datagram(remote: responderEndpoint, payload: reply)) }
                    }
                },
                send: { datagram in
                    guard !self.sendsFail else { return .fail(.sendFailed("network is down")) }
                    self.lock.withLock { self.datagrams.append(datagram) }
                    self.sink.yield(datagram)
                    return .just(())
                },
                close: { .just(()) }
            ))
        }
    }
}

/// `TestClock` never advances on its own: only the tick at subscription fires.
private func world(_ responder: FakeResponder, clock: AnyClock<Duration> = TestClock().eraseToAnyClock()) -> MDNSWorld {
    MDNSWorld(transport: responder.transport, clock: clock)
}

@Suite struct MDNSSessionTests {
    @Test func browseFindsTheHomePod() async {
        let responder = FakeResponder(reply: homePodResponse)
        let result = await MDNS.browse(serviceType: airplay, configuration: configuration)
            .run(world(responder))
            .compactMap { $0.right }
            .first { !$0.isEmpty }
            .firstResultTask()
            .run()
        #expect(result == .success([speakerInstance]))
        #expect(responder.sent.first?.remote == MDNS.group)
        #expect(responder.sent.first.map { DNSCodec.decoder.run($0.payload) } == .success(ptrQuery))
    }

    @Test func undecodableDatagramIsADiagnosticAndBrowsingGoesOn() async {
        let responder = FakeResponder(reply: homePodResponse, junkFirst: true)
        let result = await MDNS.browse(serviceType: airplay, configuration: configuration)
            .run(world(responder))
            .prefix { $0.right.map(\.isEmpty) ?? true }
            .collect()
            .firstResultTask()
            .run()
        let diagnostics = ((try? result?.get()) ?? []).compactMap { $0.left }
        #expect(diagnostics.count == 1)
        #expect(diagnostics.first.map { if case .undecodable(junk, _) = $0 { true } else { false } } == true)
    }

    @Test func theSocketIsBoundOnTheWorldsInterface() async {
        // The transport refuses every binding, naming the interface it was asked for.
        let transport = UDPTransport { binding in .fail(.bindFailed(binding.multicast?.interface ?? "system's choice")) }
        let bound = { (interface: String?) in
            await MDNS.session(.browse(serviceType: airplay), configuration: configuration)
                .run(MDNSWorld(transport: transport, clock: TestClock().eraseToAnyClock(), interface: interface))
                .firstResultTask()
                .run()
                .map { $0.map { _ in "bound" } }
        }
        #expect(await bound("192.168.1.30") == .failure(.transport(.bindFailed("192.168.1.30"))))
        #expect(await bound(nil) == .failure(.transport(.bindFailed("system's choice"))))
        #expect(MDNS.binding == MDNS.binding(interface: nil))
    }

    @Test func failedSendIsADiagnosticAndTheSessionGoesOn() async {
        let responder = FakeResponder(reply: nil, sendsFail: true)
        let result = await MDNS.session(.browse(serviceType: airplay), configuration: configuration)
            .run(world(responder))
            .collect(2)
            .firstResultTask()
            .run()
        let events = (try? result?.get()) ?? []
        #expect(events.first?.left == .sendFailed(ptrQuery, .sendFailed("network is down")))
        #expect(events.last?.right?.query == .browse(serviceType: airplay))
    }

    @Test func resolveReturnsHostPortAddressesAndTXT() async {
        let responder = FakeResponder(reply: homePodResponse)
        let result = await MDNS.resolve(instance: speaker, timeout: .seconds(5), configuration: configuration)
            .run(world(responder))
            .firstResultTask()
            .run()
        #expect(result == .success(speakerInstance))
    }

    /// `ImmediateClock` jumps to every deadline, so the timer runs past the timeout at once.
    @Test func resolveTimesOut() async {
        let responder = FakeResponder(reply: nil)
        let result = await MDNS.resolve(instance: speaker, timeout: .seconds(5), configuration: configuration)
            .run(world(responder, clock: ImmediateClock().eraseToAnyClock()))
            .firstResultTask()
            .run()
        #expect(result == .failure(.timedOut))
    }

    @Test func bindFailureIsTyped() async {
        let result = await MDNS.browse(serviceType: airplay, configuration: configuration)
            .run(MDNSWorld(transport: .unavailable, clock: TestClock().eraseToAnyClock()))
            .firstResultTask()
            .run()
        #expect(result == .failure(.transport(.bindFailed("this runtime does not open UDP sockets"))))
    }
}

// swiftlint:enable discouraged_optional_collection
