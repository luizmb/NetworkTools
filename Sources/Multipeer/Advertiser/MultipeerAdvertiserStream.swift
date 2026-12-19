// SPDX-License-Identifier: Apache-2.0

// MCNearbyServiceAdvertiser exposes discoveryInfo as [String: String]? where nil (no TXT
// data) is semantically distinct from [:] (empty TXT data), so the optional collection is
// kept intentionally.
// swiftlint:disable discouraged_optional_collection
#if canImport(MultipeerConnectivity)
import Foundation
import FP
@preconcurrency import MultipeerConnectivity
import ReactiveConcurrency

public extension Multipeer<MultipeerAdvertiserEvent, Error> {
    /// Advertises this peer under `serviceType`.
    ///
    /// A fresh advertiser, made by ``MultipeerWorld/advertiser``, starts on each subscription; advertising
    /// stops when the subscription ends. A failure to start fails the stream. Invitations arrive only
    /// while the main run loop runs (see ``MultipeerWorld``).
    ///
    /// ```swift
    /// Multipeer.advertise(myselfAsPeer: me, serviceType: "myapp").runReader(.live)
    /// ```
    /// - Parameters:
    ///   - myselfAsPeer: This device's peer.
    ///   - serviceType: The service type, 1–15 lowercase ASCII letters, digits and hyphens.
    ///   - discoveryInfo: Key-value pairs browsers see; `nil` for none.
    /// - Returns: The advertiser events, once run with a ``MultipeerWorld``.
    static func advertise(
        myselfAsPeer: MCPeerID,
        serviceType: String,
        discoveryInfo: [String: String]? = nil
    ) -> Multipeer<MultipeerAdvertiserEvent, Error> {
        Reader { world in
            Publisher { continuation in
                let delegate = MultipeerAdvertiserStreamDelegate(
                    continuation: continuation,
                    advertiser: world.advertiser(myselfAsPeer, serviceType, discoveryInfo)
                )
                delegate.start()
                await continuation.suspendUntilCancelled()
                delegate.stop()
            }
        }
    }
}

private final class MultipeerAdvertiserStreamDelegate: NSObject, MCNearbyServiceAdvertiserDelegate, @unchecked Sendable {
    private let continuation: Publisher<MultipeerAdvertiserEvent, Error>.Continuation
    private let advertiser: MCNearbyServiceAdvertiser

    init(continuation: Publisher<MultipeerAdvertiserEvent, Error>.Continuation, advertiser: MCNearbyServiceAdvertiser) {
        self.continuation = continuation
        self.advertiser = advertiser
        super.init()
        advertiser.delegate = self
    }

    func start() {
        advertiser.startAdvertisingPeer()
    }

    func stop() {
        advertiser.stopAdvertisingPeer()
    }

    func advertiser(
        _ advertiser: MCNearbyServiceAdvertiser,
        didReceiveInvitationFromPeer peerID: MCPeerID,
        withContext context: Data?,
        invitationHandler: @escaping (Bool, MCSession?) -> Void
    ) {
        continuation.yield(.didReceiveInvitationFromPeer(peerID, context: context, handler: invitationHandler))
    }

    func advertiser(_ advertiser: MCNearbyServiceAdvertiser, didNotStartAdvertisingPeer error: Error) {
        continuation.fail(error)
    }
}
#endif
// swiftlint:enable discouraged_optional_collection
