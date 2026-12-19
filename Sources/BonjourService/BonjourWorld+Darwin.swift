// SPDX-License-Identifier: Apache-2.0

#if canImport(Network)
import Foundation
@preconcurrency import Network

/// The effects Bonjour needs on Apple platforms, supplied at the application's boundary through
/// `Reader`: how browsers, resolvers and listeners are made, and where they run.
/// ``bonjourBrowserStream(serviceType:domain:)``, ``bonjourResolve(_:timeout:)`` and
/// ``bonjourListenerStream(serviceType:serviceName:port:txt:until:)`` have no effect of their own,
/// so tests and apps choose all of them here.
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

    /// Creates the TCP listener for a port (0 for any). Its service and handlers are set by
    /// ``bonjourListenerStream(serviceType:serviceName:port:txt:until:)``.
    public let listener: @Sendable (_ port: UInt16) -> Result<NWListener, Error>
    /// The queue listeners, and the connections they accept, run on and report on.
    public let listenerQueue: DispatchQueue

    /// Creates a world from its factories and schedulers.
    /// - Parameters:
    ///   - browser: Creates the browser for a service type and domain.
    ///   - browserQueue: The queue browsers run on.
    ///   - resolver: Creates the `NetService` that resolves a discovered service.
    ///   - resolverRunLoop: The running run loop resolvers are scheduled on.
    ///   - listener: Creates the TCP listener for a port.
    ///   - listenerQueue: The queue listeners and their connections run on.
    public init(
        browser: @escaping @Sendable (_ serviceType: String, _ domain: String?) -> NWBrowser,
        browserQueue: DispatchQueue,
        resolver: @escaping @Sendable (BonjourServiceInfo) -> NetService,
        resolverRunLoop: RunLoopActor,
        listener: @escaping @Sendable (_ port: UInt16) -> Result<NWListener, Error>,
        listenerQueue: DispatchQueue
    ) {
        self.browser = browser
        self.browserQueue = browserQueue
        self.resolver = resolver
        self.resolverRunLoop = resolverRunLoop
        self.listener = listener
        self.listenerQueue = listenerQueue
    }

    /// Network.framework browsers and listeners with `parameters`, and `NetService` resolvers.
    /// - Parameters:
    ///   - parameters: The browsers' and listeners' connection parameters.
    ///   - queue: The queue browsers, listeners and accepted connections run on.
    ///   - runLoop: The running run loop resolvers are scheduled on.
    /// - Returns: The world.
    public static func network(_ parameters: NWParameters, queue: DispatchQueue, runLoop: RunLoopActor) -> BonjourWorld {
        BonjourWorld(
            browser: { type, domain in NWBrowser(for: .bonjourWithTXTRecord(type: type, domain: domain), using: parameters) },
            browserQueue: queue,
            resolver: { NetService(domain: $0.domain, type: $0.type, name: $0.name) },
            resolverRunLoop: runLoop,
            listener: { port in
                Result { try NWListener(using: parameters, on: NWEndpoint.Port(rawValue: port) ?? .any) }
            },
            listenerQueue: queue
        )
    }
}
#endif
