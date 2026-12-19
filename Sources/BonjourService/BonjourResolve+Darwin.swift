// SPDX-License-Identifier: Apache-2.0

// swiftlint:disable discouraged_optional_collection
#if canImport(Network)
import Foundation
import FP
import ReactiveConcurrency

public extension Bonjour<ResolvedServiceInfo, Error> {
    /// Resolves a ``BonjourServiceInfo`` to its concrete host, port, and IP addresses.
    ///
    /// Uses `NetService` internally — the only platform API that resolves a Bonjour
    /// service name to IP addresses without opening a full connection. The public API
    /// is clean and platform-agnostic; the `NetService` usage is an implementation detail.
    ///
    /// - Parameters:
    ///   - service: The service to resolve, typically from a `Bonjour.browse(serviceType:domain:)` event.
    ///   - timeout: Maximum time (seconds) to wait for resolution. Defaults to 5 s.
    /// - Returns: Once run with a ``BonjourWorld``, a one-shot publisher of the ``ResolvedServiceInfo``
    ///   or an error. On subscription, the `NetService` is made by ``BonjourWorld/resolver`` and
    ///   scheduled on ``BonjourWorld/resolverRunLoop``, which must be running.
    ///
    /// ## Usage
    ///
    /// ```swift
    /// // Discover a service, resolve its address, then connect via WebSocket
    /// for await result in Bonjour.browse(serviceType: "_myapp._tcp.").runReader(bonjour).values {
    ///     guard case .success(.found(let info)) = result else { continue }
    ///
    ///     switch await Bonjour.resolve(info, timeout: 5).runReader(bonjour).firstResultTask().run() {
    ///     case .success(let resolved)?:
    ///         print("host:", resolved.host ?? "?")
    ///         print("port:", resolved.port ?? 0)
    ///         print("IPs:", resolved.ips)
    ///         if let url = resolved.webSocketURL() {
    ///             let conn = await URLSession.shared.webSocketConnection(with: url).run()
    ///             _ = await conn.send(.text("hello")).run()
    ///         }
    ///     case .failure(let err)?:
    ///         print("resolve failed:", err)
    ///     case nil:
    ///         break
    ///     }
    /// }
    /// ```
    static func resolve(
        _ service: BonjourServiceInfo,
        timeout: TimeInterval = 5
    ) -> Bonjour<ResolvedServiceInfo, Error> {
        Reader { world in
            Publisher.future {
                await resolveService(service, timeout: timeout, resolver: world.resolver, on: world.resolverRunLoop)
            }
        }
    }
}

/// Starts the resolve isolated to `runLoop`, so `NetService` is scheduled on its run loop, which
/// runs, never on a Swift Concurrency thread's, which doesn't.
private func resolveService(
    _ service: BonjourServiceInfo,
    timeout: TimeInterval,
    resolver: @Sendable (BonjourServiceInfo) -> NetService,
    on runLoop: isolated RunLoopActor
) async -> Result<ResolvedServiceInfo, Error> {
    await withCheckedContinuation { continuation in
        let netService = resolver(service)
        let delegate = NetServiceResolveDelegate(netService: netService, continuation: continuation)
        netService.delegate = delegate
        netService.schedule(in: .current, forMode: .default)
        netService.resolve(withTimeout: timeout)
    }
}

// MARK: - Error

/// Errors specific to `Bonjour.resolve(_:timeout:)`.
public enum BonjourResolveError: Error {
    /// Resolution failed; `errorDict` contains `NSNetServicesErrorDomain` and
    /// `NSNetServicesErrorCode` keys matching `NSNetServicesError` constants.
    case didNotResolve(errorDict: [String: NSNumber])
}

// MARK: - Private delegate

private final class NetServiceResolveDelegate: NSObject, NetServiceDelegate, @unchecked Sendable {
    // Strong reference to netService prevents premature deallocation while the
    // async frame holds this delegate alive via strongSelf below.
    private let netService: NetService
    private var continuation: CheckedContinuation<Result<ResolvedServiceInfo, Error>, Never>?
    // Self-retention: breaks the cycle in finish(_:) once the result is delivered.
    private var strongSelf: NetServiceResolveDelegate?

    init(
        netService: NetService,
        continuation: CheckedContinuation<Result<ResolvedServiceInfo, Error>, Never>
    ) {
        self.netService = netService
        self.continuation = continuation
        super.init()
        strongSelf = self
    }

    func netServiceDidResolveAddress(_ sender: NetService) {
        let txt: [String: String]? = sender.txtRecordData()
            .map(NetService.dictionary(fromTXTRecord:))
            .map { $0.compactMapValues { String(data: $0, encoding: .utf8) } }
        finish(.success(ResolvedServiceInfo(
            name: sender.name,
            type: sender.type,
            domain: sender.domain,
            host: sender.hostName,
            port: UInt16(exactly: sender.port),
            ips: sender.parsedAddresses(),
            txt: txt
        )))
    }

    func netService(_ sender: NetService, didNotResolve errorDict: [String: NSNumber]) {
        finish(.failure(BonjourResolveError.didNotResolve(errorDict: errorDict)))
    }

    /// Delivers the result once; later calls do nothing.
    private func finish(_ result: Result<ResolvedServiceInfo, Error>) {
        continuation?.resume(returning: result)
        continuation = nil
        strongSelf = nil
        netService.stop()
    }
}
#endif
// swiftlint:enable discouraged_optional_collection
