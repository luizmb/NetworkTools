// SPDX-License-Identifier: Apache-2.0

#if canImport(NIOPosix)
import FP
import NIOPosix
import ReactiveConcurrency
import Testing
import UDP
import UDPNIO

private let loopback = UDPBinding(host: "127.0.0.1", port: 0, reuseAddress: false, broadcast: false, multicast: nil)

@Suite struct UDPNIOTests {
    let udp = UDPTransport.nio.runReader(UDPNIOWorld(group: MultiThreadedEventLoopGroup(numberOfThreads: 1)))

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

    @Test func bindingAnInvalidAddressFails() async {
        let result = await udp.bind(UDPBinding(host: "not-an-ip", port: 0, reuseAddress: false, broadcast: false, multicast: nil))
            .firstResultTask()
            .run()
        #expect(result.map { if case .failure(.bindFailed) = $0 { true } else { false } } == true)
    }
}
#endif
