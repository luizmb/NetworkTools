// SPDX-License-Identifier: Apache-2.0

#if canImport(Network)
import Foundation
@preconcurrency import Network

/// The effects Bonjour needs on Apple platforms, supplied at the application's boundary through
/// `Reader`: how browsers and resolvers are made, and where they run.
/// ``bonjourBrowserStream(serviceType:domain:)`` and ``bonjourResolve(_:timeout:)`` have no effect
/// of their own, so tests and apps choose all of them here.
///
/// ```swift
/// // An app: its main queue and main run loop are running.
/// let bonjour = BonjourWorld.network(.tcp, queue: .main, runLoop: .main)
/// // A command-line tool: its async main doesn't run the main run loop, so give resolves a thread.
/// let bonjour = BonjourWorld.network(.tcp, queue: .main, runLoop: .thread())
///
/// bonjourBrowserStream(serviceType: "_airplay._tcp.").runReader(bonjour)
/// ```
public struct BonjourWorld: Sendable {
    /// Creates the browser for a service type and domain (`nil` for the default domains).
    public let browser: @Sendable (_ serviceType: String, _ domain: String?) -> NWBrowser
    /// The queue browsers run on and deliver results on.
    public let browserQueue: DispatchQueue
    /// Creates the `NetService` that resolves a discovered service.
    public let resolver: @Sendable (BonjourServiceInfo) -> NetService
    /// The actor whose running run loop resolvers are scheduled on; `NetService` reports, and
    /// times out, only while that run loop runs.
    public let resolverRunLoop: RunLoopActor

    /// Creates a world from its factories and schedulers.
    /// - Parameters:
    ///   - browser: Creates the browser for a service type and domain.
    ///   - browserQueue: The queue browsers run on.
    ///   - resolver: Creates the `NetService` that resolves a discovered service.
    ///   - resolverRunLoop: The running run loop resolvers are scheduled on.
    public init(
        browser: @escaping @Sendable (_ serviceType: String, _ domain: String?) -> NWBrowser,
        browserQueue: DispatchQueue,
        resolver: @escaping @Sendable (BonjourServiceInfo) -> NetService,
        resolverRunLoop: RunLoopActor
    ) {
        self.browser = browser
        self.browserQueue = browserQueue
        self.resolver = resolver
        self.resolverRunLoop = resolverRunLoop
    }

    /// Network.framework browsers with `parameters`, and `NetService` resolvers.
    /// - Parameters:
    ///   - parameters: The browser's connection parameters.
    ///   - queue: The queue browsers run on.
    ///   - runLoop: The running run loop resolvers are scheduled on.
    /// - Returns: The world.
    public static func network(_ parameters: NWParameters, queue: DispatchQueue, runLoop: RunLoopActor) -> BonjourWorld {
        BonjourWorld(
            browser: { type, domain in NWBrowser(for: .bonjourWithTXTRecord(type: type, domain: domain), using: parameters) },
            browserQueue: queue,
            resolver: { NetService(domain: $0.domain, type: $0.type, name: $0.name) },
            resolverRunLoop: runLoop
        )
    }
}
#endif
