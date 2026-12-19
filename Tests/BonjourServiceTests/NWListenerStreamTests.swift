// SPDX-License-Identifier: Apache-2.0

#if canImport(Network)
import BonjourService
import Foundation
import FP
import ReactiveConcurrency
import Testing

@Suite struct NWListenerStreamTests {
    /// Advertises on the real network (loopback is enough for Network.framework to register), then
    /// withdraws on `until`.
    @Test func listensRegistersAndWithdrawsOnStop() async {
        let (stopSignal, stop) = AsyncStream<Void>.makeStream()
        let world = BonjourWorld.network(.tcp, queue: DispatchQueue(label: "bonjour-test"), runLoop: .main)
        let labels = await bonjourListenerStream(
            serviceType: "_ntlistenertest._tcp",
            serviceName: "NetworkTools listener test",
            txt: ["v": "1"],
            until: Publisher { continuation in
                for await _ in stopSignal {
                    continuation.yield(())
                    continuation.finish()
                    return
                }
            }
        )
        .runReader(world)
        .handleEvents(receiveOutput: { if case .registered = $0 { stop.yield(()) } })
        .map { event in
            switch event {
            case let .ready(port): port.map { $0 > 0 } == true ? "ready" : "no port"
            case .newConnection: "connection"
            case let .registered(name): "registered \(name)"
            case .unregistered: "unregistered"
            }
        }
        .collect()
        .firstResultTask()
        .run()
        #expect((try? labels?.get()) == ["ready", "registered NetworkTools listener test", "unregistered"])
    }
}
#endif
