// SPDX-License-Identifier: Apache-2.0

import Foundation
import FP
import Hourglass
import PTP
import ReactiveConcurrency
import Testing
import UDP

/// An in-memory network: each host's bound ports get what other hosts send them. Datagrams sent to a port
/// before it is bound wait for it, so tests don't depend on which side starts first.
private final class Wires: @unchecked Sendable {
    // @unchecked: test-only; `lock` guards `inboxes` and `waiting`, the only mutable state.
    private let lock = NSLock()
    private var inboxes: [UDPEndpoint: AsyncStream<Datagram>.Continuation] = [:]
    private var waiting: [UDPEndpoint: [Datagram]] = [:]

    func register(_ endpoint: UDPEndpoint, _ inbox: AsyncStream<Datagram>.Continuation) {
        let early = lock.withLock {
            inboxes[endpoint] = inbox
            return waiting.removeValue(forKey: endpoint) ?? []
        }
        early.forEach { inbox.yield($0) }
    }

    func deliver(_ datagram: Datagram, to endpoint: UDPEndpoint) {
        let inbox = lock.withLock {
            guard let inbox = inboxes[endpoint] else {
                waiting[endpoint, default: []].append(datagram)
                return AsyncStream<Datagram>.Continuation?.none
            }
            return inbox
        }
        inbox?.yield(datagram)
    }

    func transport(host: String) -> UDPTransport {
        UDPTransport { binding in
            Publisher { continuation async throws(UDPError) in
                let (stream, inbox) = AsyncStream<Datagram>.makeStream()
                let local = UDPEndpoint(host: host, port: binding.port)
                self.register(local, inbox)
                continuation.yield(UDPSocket(
                    localPort: binding.port,
                    receive: DeferredStream { stream }.eraseToPublisher().setFailureType(to: UDPError.self),
                    send: { datagram in
                        Publisher { sent async throws(UDPError) in
                            self.deliver(Datagram(remote: local, payload: datagram.payload), to: datagram.remote)
                            sent.yield(())
                        }
                    },
                    close: { .just(()) }
                ))
            }
        }
    }
}

@Suite struct PTPSessionTests {
    @Test func aReceiverMeasuresATransmitterOverTheNetwork() async throws {
        let wires = Wires()
        let clock = ContinuousClock().eraseToAnyClock()
        let identity = PTPPortIdentity(clockIdentity: 0xBBBB_BBFF_FEBB_BBBB, portNumber: 1)
        let receiver = PTPSession.clock(PTPTimeReceiverConfiguration(identity: identity))
            .runReader(PTPWorld(transport: wires.transport(host: "receiver"), clock: clock))
        let transmitter = PTPSession.timeTransmitter(
            PTPTimeTransmitterConfiguration(identity: transmitter, origin: .seconds(1_000)),
            peers: .just(["receiver"])
        )
        .runReader(PTPWorld(transport: wires.transport(host: "transmitter"), clock: clock))
        .compactMap { _ in PTPClock?.none }
        let first = await receiver
            .merge(with: transmitter)
            .first()
            .firstResultTask()
            .run()
        let offset = try #require(try first?.get()).offset
        let error: Duration = offset - .seconds(1_000)
        #expect(error > .milliseconds(-50) && error < .milliseconds(50))
    }

    @Test func undecodableDatagramsAreReportedAndTheSessionGoesOn() async throws {
        let wires = Wires()
        let clock = ContinuousClock().eraseToAnyClock()
        let events = PTPSession.timeReceiver(PTPTimeReceiverConfiguration(identity: transmitter))
            .runReader(PTPWorld(transport: wires.transport(host: "receiver"), clock: clock))
        // Sent before the receiver binds: the network holds it until port 320 opens.
        wires.deliver(Datagram(remote: UDPEndpoint(host: "x", port: 320), payload: [1, 2, 3]), to: UDPEndpoint(host: "receiver", port: 320))
        let first = await events.first().firstResultTask().run()
        guard case let .left(.undecodable(datagram, _)) = try #require(try first?.get()) else { return #expect(Bool(false)) }
        #expect(datagram.payload == [1, 2, 3])
    }
}
