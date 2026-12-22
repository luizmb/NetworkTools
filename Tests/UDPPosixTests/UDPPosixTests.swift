// SPDX-License-Identifier: Apache-2.0

#if canImport(Darwin) || canImport(Glibc) || canImport(Musl) || canImport(Android)
import Dispatch
import Foundation
import FP
import ReactiveConcurrency
import Testing
import UDP
import UDPPosix

private let loopback = UDPBinding(host: "127.0.0.1", port: 0, reuseAddress: false, broadcast: false, multicast: nil)

@Suite struct UDPPosixTests {
    let udp = UDPTransport.posix.run(
        UDPPosixWorld(queue: DispatchQueue(label: "UDPPosixTests"), clock: ContinuousClock().eraseToAnyClock())
    )

    private func roundTrip(_ payload: [UInt8]) async -> (datagram: Datagram, senderPort: UInt16)? {
        let result = await udp.bind(loopback)
            .zip(udp.bind(loopback))
            .flatMap { receiver, sender in
                receiver.receive
                    .first()
                    .merge(with: sender.send(Datagram(remote: UDPEndpoint(host: "127.0.0.1", port: receiver.localPort), payload: payload))
                        .flatMap { _ in Publisher<Datagram, UDPError>.empty() })
                    .first()
                    .map { (datagram: $0, senderPort: sender.localPort) }
            }
            .firstResultTask()
            .run()
        return try? result?.get()
    }

    @Test func datagramsTravelBetweenTwoSockets() async {
        let received = await roundTrip([1, 2, 3])
        #expect(received?.datagram.payload == [1, 2, 3])
        #expect(received?.datagram.remote == UDPEndpoint(host: "127.0.0.1", port: received?.senderPort ?? 0))
    }

    @Test func receivedDatagramsCarryTheKernelsWallClockTimestamp() async {
        let before = Date().timeIntervalSince1970
        let received = await roundTrip([42])
        let after = Date().timeIntervalSince1970
        guard case let .kernel(sinceEpoch)? = received?.datagram.receivedAt else {
            Issue.record("expected a kernel timestamp, got \(String(describing: received?.datagram.receivedAt))")
            return
        }
        let seconds = Double(sinceEpoch.components.seconds) + Double(sinceEpoch.components.attoseconds) / 1e18
        #expect(seconds >= before - 1)
        #expect(seconds <= after + 1)
    }

    @Test func emptyDatagramsArrive() async {
        let received = await roundTrip([])
        #expect(received?.datagram.payload.isEmpty == true)
    }

    @Test func aLargeDatagramArrivesWhole() async {
        let payload = (0 ..< 9_000).map { UInt8(truncatingIfNeeded: $0) }
        let received = await roundTrip(payload)
        #expect(received?.datagram.payload == payload)
    }

    @Test func multicastOnAnAddressNoInterfaceHasFails() async {
        // 192.0.2.1 is TEST-NET-1 (RFC 5737): no machine's interface has it.
        let multicast = UDPMulticast(groups: ["224.0.0.251"], ttl: 255, loopback: true, interface: "192.0.2.1")
        let result = await udp.bind(UDPBinding(host: "0.0.0.0", port: 0, reuseAddress: true, broadcast: false, multicast: multicast))
            .firstResultTask()
            .run()
        #expect(result.map { if case .failure(.joinFailed) = $0 { true } else { false } } == true)
    }

    @Test func aBatchArrivesWholeAndInOrder() async {
        let result = await udp.bind(loopback)
            .zip(udp.bind(loopback))
            .flatMap { receiver, sender in
                receiver.receive
                    .prefix(3)
                    .merge(with: sender
                        .sendAll((1...3).map { Datagram(remote: UDPEndpoint(host: "127.0.0.1", port: receiver.localPort), payload: [$0]) })
                        .flatMap { _ in Publisher<Datagram, UDPError>.empty() })
                    .prefix(3)
                    .map(\.payload)
                    .collect()
            }
            .firstResultTask()
            .run()
        #expect((try? result?.get()) == [[1], [2], [3]])
    }

    @Test func bindingAnInvalidAddressFails() async {
        let result = await udp.bind(UDPBinding(host: "not-an-ip", port: 0, reuseAddress: false, broadcast: false, multicast: nil))
            .firstResultTask()
            .run()
        #expect(result.map { if case .failure(.bindFailed) = $0 { true } else { false } } == true)
    }

    @Test func joiningAnInvalidGroupFails() async {
        let multicast = UDPMulticast(groups: ["not-a-group"], ttl: 255, loopback: true)
        let result = await udp.bind(UDPBinding(host: "0.0.0.0", port: 0, reuseAddress: true, broadcast: false, multicast: multicast))
            .firstResultTask()
            .run()
        #expect(result.map { if case .failure(.joinFailed) = $0 { true } else { false } } == true)
    }

    @Test func sendingToAnInvalidAddressFails() async {
        let result = await udp.bind(loopback)
            .flatMap { $0.send(Datagram(remote: UDPEndpoint(host: "nowhere", port: 9), payload: [1])) }
            .firstResultTask()
            .run()
        #expect(result.map { if case .failure(.sendFailed) = $0 { true } else { false } } == true)
    }
}
#endif
