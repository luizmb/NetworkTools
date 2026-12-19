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
/// runs, never on a Swift Concurrency thread's, which doesn't. Cancelling the subscription stops the
/// `NetService` at once instead of letting it run until the timeout.
private func resolveService(
    _ service: BonjourServiceInfo,
    timeout: TimeInterval,
    resolver: @Sendable (BonjourServiceInfo) -> NetService,
    on runLoop: isolated RunLoopActor
) async -> Result<ResolvedServiceInfo, Error> {
    let delegate = NetServiceResolveDelegate(netService: resolver(service), runLoop: runLoop.cfRunLoop)
    return await withTaskCancellationHandler {
        await withCheckedContinuation { continuation in
            delegate.start(timeout: timeout, continuation: continuation)
        }
    } onCancel: {
        delegate.cancel()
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
    // @unchecked: `continuation` and `strongSelf` are read and written only on `runLoop`'s thread:
    // `start` runs there (the caller is isolated to the RunLoopActor), the NetService callbacks
    // arrive there, and `cancel` hops there with CFRunLoopPerformBlock.
    private let netService: NetService
    private let runLoop: CFRunLoop
    private var continuation: CheckedContinuation<Result<ResolvedServiceInfo, Error>, Never>?
    // Self-retention while resolving: breaks the cycle in finish(_:) once the result is delivered.
    private var strongSelf: NetServiceResolveDelegate?

    init(netService: NetService, runLoop: CFRunLoop) {
        self.netService = netService
        self.runLoop = runLoop
        super.init()
    }

    /// Schedules the resolve on the current run loop, which is `runLoop`.
    func start(timeout: TimeInterval, continuation: CheckedContinuation<Result<ResolvedServiceInfo, Error>, Never>) {
        self.continuation = continuation
        strongSelf = self
        netService.delegate = self
        netService.schedule(in: .current, forMode: .default)
        netService.resolve(withTimeout: timeout)
    }

    /// Stops the resolve from any thread. The block runs on `runLoop` after `start`'s job, so it
    /// always finds the resolve started.
    func cancel() {
        CFRunLoopPerformBlock(runLoop, CFRunLoopMode.defaultMode.rawValue) {
            self.finish(.failure(CancellationError()))
        }
        CFRunLoopWakeUp(runLoop)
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
