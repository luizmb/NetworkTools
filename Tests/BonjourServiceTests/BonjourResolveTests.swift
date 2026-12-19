// SPDX-License-Identifier: Apache-2.0

#if canImport(Network)
import BonjourService
import Foundation
import FP
import Network
import ReactiveConcurrency
import Testing

/// A `NetService` that records when it is stopped. Test double: `stopped` is written on the resolver's
/// run loop thread and read by the test after it waits; `lock` orders the two.
private final class RecordingNetService: NetService, @unchecked Sendable {
    private let lock = NSLock()
    private var stopCount = 0

    var stopped: Bool { lock.withLock { stopCount > 0 } }

    override func stop() {
        lock.withLock { stopCount += 1 }
        super.stop()
    }
}

@Suite struct BonjourResolveTests {
    @Test func cancellingAResolveStopsTheNetServiceAtOnce() async {
        let service = RecordingNetService(domain: "local.", type: "_ntnothing._tcp.", name: "NetworkTools ghost")
        let world = BonjourWorld(
            browser: { type, domain in NWBrowser(for: .bonjour(type: type, domain: domain), using: .tcp) },
            browserQueue: DispatchQueue(label: "browse-test"),
            resolver: { _ in service },
            resolverRunLoop: .thread(),
            listener: { _ in .failure(CancellationError()) },
            listenerQueue: DispatchQueue(label: "listen-test")
        )
        let ghost = BonjourServiceInfo(name: "NetworkTools ghost", type: "_ntnothing._tcp.", domain: "local.")
        let resolve = Bonjour.resolve(ghost, timeout: 30).runReader(world)

        let start = Date()
        await withTaskGroup(of: Void.self) { group in
            group.addTask { _ = await resolve.firstResultTask().run() }
            try? await Task.sleep(for: .milliseconds(300))
            group.cancelAll()
        }
        try? await Task.sleep(for: .milliseconds(200))

        #expect(service.stopped)
        #expect(Date().timeIntervalSince(start) < 5)
    }
}
#endif
