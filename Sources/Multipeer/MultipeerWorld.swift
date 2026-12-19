// SPDX-License-Identifier: Apache-2.0

// MCNearbyServiceAdvertiser takes discoveryInfo as [String: String]? where nil (no TXT data) is
// semantically distinct from [:] (empty TXT data), so the optional collection is kept intentionally.
// swiftlint:disable discouraged_optional_collection
#if canImport(MultipeerConnectivity)
import FP
@preconcurrency import MultipeerConnectivity
import ReactiveConcurrency

/// A Multipeer operation: a `Reader` of ``MultipeerWorld`` whose result is a `Publisher`.
///
/// ```swift
/// Multipeer.browse(myselfAsPeer: me, serviceType: "myapp").runReader(.live)
/// Multipeer.advertise(myselfAsPeer: me, serviceType: "myapp").runReader(.live)
/// ```
public typealias Multipeer<Output: Sendable, Failure: Error> = Reader<MultipeerWorld, Publisher<Output, Failure>>

/// The effects Multipeer needs, supplied at the application's boundary through `Reader`: how browsers
/// and advertisers are made. `Multipeer.browse(myselfAsPeer:serviceType:)` and
/// `Multipeer.advertise(myselfAsPeer:serviceType:discoveryInfo:)` have no effect of their own.
///
/// MultipeerConnectivity discovers peers and calls its delegates only while the **main run loop** runs,
/// whichever thread starts it, so it takes no queue or run loop. Apps always run it. A command-line tool
/// runs it with an `async main` or `RunLoop.main.run()`, but not with `dispatchMain()`, which serves the
/// main queue without running the run loop.
public struct MultipeerWorld: Sendable {
    /// Creates the browser for this peer and a service type.
    public let browser: @Sendable (_ peer: MCPeerID, _ serviceType: String) -> MCNearbyServiceBrowser
    /// Creates the advertiser for this peer, a service type and its discovery info (`nil` for none).
    public let advertiser: @Sendable (
        _ peer: MCPeerID,
        _ serviceType: String,
        _ discoveryInfo: [String: String]?
    ) -> MCNearbyServiceAdvertiser

    /// Creates a world from its factories.
    /// - Parameters:
    ///   - browser: Creates the browser for this peer and a service type.
    ///   - advertiser: Creates the advertiser for this peer, a service type and its discovery info.
    public init(
        browser: @escaping @Sendable (_ peer: MCPeerID, _ serviceType: String) -> MCNearbyServiceBrowser,
        advertiser: @escaping @Sendable (
            _ peer: MCPeerID,
            _ serviceType: String,
            _ discoveryInfo: [String: String]?
        ) -> MCNearbyServiceAdvertiser
    ) {
        self.browser = browser
        self.advertiser = advertiser
    }

    /// MultipeerConnectivity's own browsers and advertisers.
    public static let live = MultipeerWorld(
        browser: { MCNearbyServiceBrowser(peer: $0, serviceType: $1) },
        advertiser: { MCNearbyServiceAdvertiser(peer: $0, discoveryInfo: $2, serviceType: $1) }
    )
}
#endif
// swiftlint:enable discouraged_optional_collection
