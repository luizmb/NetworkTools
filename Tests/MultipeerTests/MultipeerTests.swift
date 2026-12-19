// SPDX-License-Identifier: Apache-2.0

#if canImport(MultipeerConnectivity)
import Foundation
import FP
@testable import Multipeer
@preconcurrency import MultipeerConnectivity
import ReactiveConcurrency
import Testing

// Smoke tests for surface API shape — full integration testing requires two devices and is
// out of scope here. These tests cover deferred-execution semantics and lock-protected
// multicast plumbing.

// MARK: - Multicast (PassthroughSubject)

/// Verifies the multicast fan-out that `MultipeerSession`'s `messagesStream` / `connectionsStream`
/// rely on (both are backed by RC `PassthroughSubject`).
@Suite("Multicast")
struct MulticastTests {
    @Test func subjectFansOutToAllSubscribers() async {
        let subject = PassthroughSubject<Int, Never>()

        async let collectedA: [Int] = collect(subject.eraseToPublisher(), count: 3)
        async let collectedB: [Int] = collect(subject.eraseToPublisher(), count: 3)

        // Give both subscribers a moment to register before sending.
        try? await Task.sleep(nanoseconds: 20_000_000)
        subject.send(1)
        subject.send(2)
        subject.send(3)

        let (resultA, resultB) = await (collectedA, collectedB)
        #expect(resultA == [1, 2, 3])
        #expect(resultB == [1, 2, 3])
    }

    @Test func completionEndsAllSubscribers() async {
        let subject = PassthroughSubject<Int, Never>()
        async let drained: [Int] = {
            var out: [Int] = []
            for await value in subject.eraseToPublisher().values {
                out.append(value)
            }
            return out
        }()

        try? await Task.sleep(nanoseconds: 20_000_000)
        subject.send(42)
        subject.send(completion: .finished)

        #expect(await drained == [42])
    }

    private func collect(_ publisher: Publisher<Int, Never>, count: Int) async -> [Int] {
        var out: [Int] = []
        for await value in publisher.values {
            out.append(value)
            if out.count == count { break }
        }
        return out
    }
}

// MARK: - Browse and advertise

/// A world whose factories report each browser and advertiser they make.
func countingWorld(browsers: Confirmation, advertisers: Confirmation) -> MultipeerWorld {
    MultipeerWorld(
        browser: { peer, type in
            browsers()
            return MultipeerWorld.live.browser(peer, type)
        },
        advertiser: { peer, type, info in
            advertisers()
            return MultipeerWorld.live.advertiser(peer, type, info)
        }
    )
}

@Suite("Browse and advertise")
struct BrowseAdvertiseTests {
    @Test func runningTheReaderCreatesNothingUntilSubscribed() async {
        let peer = MCPeerID(displayName: "tester")
        await confirmation(expectedCount: 0) { browsers in
            await confirmation(expectedCount: 0) { advertisers in
                let world = countingWorld(browsers: browsers, advertisers: advertisers)
                _ = Multipeer.browse(myselfAsPeer: peer, serviceType: "ms-test").runReader(world)
                _ = Multipeer.advertise(myselfAsPeer: peer, serviceType: "ms-test").runReader(world)
            }
        }
    }

    @Test func aBrowserFindsAnAdvertiserOnThisDevice() async throws {
        let serviceType = "nt-mptest"
        let advertiser = MCPeerID(displayName: "nt-mptest-advertiser")
        let advertise = Multipeer.advertise(myselfAsPeer: advertiser, serviceType: serviceType, discoveryInfo: ["k": "v"])
            .runReader(.live)
            .compactMap { _ in MultipeerBrowserEvent?.none }
        let found = await Multipeer.browse(myselfAsPeer: MCPeerID(displayName: "browser"), serviceType: serviceType)
            .runReader(.live)
            .merge(with: advertise)
            .filter { event in
                guard case let .foundPeer(peer, _, _) = event else { return false }
                return peer.displayName == advertiser.displayName
            }
            .map { event in
                guard case let .foundPeer(_, info, _) = event else { return [String: String]() }
                return info ?? [:]
            }
            .timeout(.seconds(20), clock: ContinuousClock(), error: MultipeerTestTimeout())
            .first()
            .firstResultTask()
            .run()
        #expect(try found?.get() == ["k": "v"])
    }
}

struct MultipeerTestTimeout: Error {}

// MARK: - Session API surface

@Suite("MultipeerSession")
struct MultipeerSessionTests {
    @Test func sessionExposesPublisherAPIs() {
        let peer = MCPeerID(displayName: "tester")
        let session = MultipeerSession(myselfAsPeer: peer)

        // Just touch the API surface to ensure it type-checks and constructs.
        _ = session.messagesStream
        _ = session.connectionsStream
        _ = session.sendTask(Data(), to: peer)
        _ = session.sendToAllTask(Data())

        #expect(session.session.myPeerID == peer)
    }
}
#endif
