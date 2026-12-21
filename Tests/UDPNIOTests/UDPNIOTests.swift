// SPDX-License-Identifier: Apache-2.0

#if canImport(NIOPosix)
import FP
import Hourglass
import NIOPosix
import ReactiveConcurrency
import Testing
import UDP
import UDPNIO

private let loopback = UDPBinding(host: "127.0.0.1", port: 0, reuseAddress: false, broadcast: false, multicast: nil)

@Suite struct UDPNIOTests {
    let udp = UDPTransport.nio.run(
        UDPNIOWorld(group: MultiThreadedEventLoopGroup(numberOfThreads: 1), clock: ContinuousClock().eraseToAnyClock())
    )

    @Test func datagramsTravelBetweenTwoSockets() async {
        let result = await udp.bind(loopback)
            .zip(udp.bind(loopback))
            .flatMap { receiver, sender in
                receiver.receive
                    .first()
                    .merge(with: sender.send(Datagram(remote: UDPEndpoint(host: "127.0.0.1", port: receiver.localPort), payload: [1, 2, 3]))
                        .flatMap { _ in Publisher<Datagram, UDPError>.empty() })
                    .first()
                    .map { (datagram: $0, senderPort: sender.localPort) }
            }
            .firstResultTask()
            .run()
        let received = try? result?.get()
        #expect(received?.datagram.payload == [1, 2, 3])
        #expect(received?.datagram.remote == UDPEndpoint(host: "127.0.0.1", port: received?.senderPort ?? 0))
    }

    @Test func receivedDatagramsAreStampedFromTheWorldsClock() async {
        let clock = TestClock()
        let stamping = UDPTransport.nio.run(
            UDPNIOWorld(group: MultiThreadedEventLoopGroup(numberOfThreads: 1), clock: clock.eraseToAnyClock())
        )
        await clock.advance(by: .seconds(7))
        let result = await stamping.bind(loopback)
            .zip(stamping.bind(loopback))
            .flatMap { receiver, sender in
                receiver.receive
                    .first()
                    .merge(with: sender.send(Datagram(remote: UDPEndpoint(host: "127.0.0.1", port: receiver.localPort), payload: [9]))
                        .flatMap { _ in Publisher<Datagram, UDPError>.empty() })
                    .first()
            }
            .firstResultTask()
            .run()
        #expect((try? result?.get())?.receivedAt == .clock(.seconds(7)))
    }

    @Test func multicastOnAnAddressNoInterfaceHasFails() async {
        // 192.0.2.1 is TEST-NET-1 (RFC 5737): no machine's interface has it.
        let multicast = UDPMulticast(groups: ["224.0.0.251"], ttl: 255, loopback: true, interface: "192.0.2.1")
        let result = await udp.bind(UDPBinding(host: "0.0.0.0", port: 0, reuseAddress: true, broadcast: false, multicast: multicast))
            .firstResultTask()
            .run()
        #expect(result.map { if case .failure(.joinFailed) = $0 { true } else { false } } == true)
    }

    @Test func bindingAnInvalidAddressFails() async {
        let result = await udp.bind(UDPBinding(host: "not-an-ip", port: 0, reuseAddress: false, broadcast: false, multicast: nil))
            .firstResultTask()
            .run()
        #expect(result.map { if case .failure(.bindFailed) = $0 { true } else { false } } == true)
    }
}
#endif
