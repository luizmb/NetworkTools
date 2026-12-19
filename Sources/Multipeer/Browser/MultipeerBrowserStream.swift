// SPDX-License-Identifier: Apache-2.0

// MCNearbyServiceBrowserDelegate hands back discoveryInfo as [String: String]? mirroring the
// underlying Bonjour TXT record (nil — no TXT — vs [:] — empty TXT — differ semantically), so
// the optional collection is kept intentionally.
// swiftlint:disable discouraged_optional_collection
#if canImport(MultipeerConnectivity)
import Foundation
import FP
@preconcurrency import MultipeerConnectivity
import ReactiveConcurrency

public extension Multipeer<MultipeerBrowserEvent, Error> {
    /// Browses for peers advertising `serviceType`.
    ///
    /// A fresh browser, made by ``MultipeerWorld/browser``, starts on each subscription; browsing stops
    /// when the subscription ends. A failure to start fails the stream. Peers are found only while the
    /// main run loop runs (see ``MultipeerWorld``).
    ///
    /// ```swift
    /// Multipeer.browse(myselfAsPeer: me, serviceType: "myapp").runReader(.live)
    /// ```
    /// - Parameters:
    ///   - myselfAsPeer: This device's peer.
    ///   - serviceType: The service type, 1–15 lowercase ASCII letters, digits and hyphens.
    /// - Returns: The browse events, once run with a ``MultipeerWorld``.
    static func browse(myselfAsPeer: MCPeerID, serviceType: String) -> Multipeer<MultipeerBrowserEvent, Error> {
        Reader { world in
            Publisher { continuation in
                let delegate = MultipeerBrowserStreamDelegate(
                    continuation: continuation,
                    browser: world.browser(myselfAsPeer, serviceType)
                )
                delegate.start()
                await continuation.suspendUntilCancelled()
                delegate.stop()
            }
        }
    }
}

private final class MultipeerBrowserStreamDelegate: NSObject, MCNearbyServiceBrowserDelegate, @unchecked Sendable {
    private let continuation: Publisher<MultipeerBrowserEvent, Error>.Continuation
    private let browser: MCNearbyServiceBrowser

    init(continuation: Publisher<MultipeerBrowserEvent, Error>.Continuation, browser: MCNearbyServiceBrowser) {
        self.continuation = continuation
        self.browser = browser
        super.init()
        browser.delegate = self
    }

    func start() {
        browser.startBrowsingForPeers()
    }

    func stop() {
        browser.stopBrowsingForPeers()
    }

    func browser(_ browser: MCNearbyServiceBrowser, foundPeer peerID: MCPeerID, withDiscoveryInfo info: [String: String]?) {
        continuation.yield(.foundPeer(peerID: peerID, info: info, browser: browser))
    }

    func browser(_ browser: MCNearbyServiceBrowser, lostPeer peerID: MCPeerID) {
        continuation.yield(.lostPeer(peerID: peerID))
    }

    func browser(_ browser: MCNearbyServiceBrowser, didNotStartBrowsingForPeers error: Error) {
        continuation.fail(error)
    }
}
#endif
// swiftlint:enable discouraged_optional_collection
