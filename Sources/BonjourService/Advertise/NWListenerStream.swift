// SPDX-License-Identifier: Apache-2.0

#if canImport(Network)
import Foundation
import FP
@preconcurrency import Network
import ReactiveConcurrency

public extension Bonjour<BonjourListenEvent, BonjourListenError> {
    /// Listens for TCP connections on `port` and advertises them over Bonjour, with Network.framework.
    ///
    /// Nothing happens until the publisher is subscribed: the world's listener is created then, so every
    /// effect (listener, queue) comes from ``BonjourWorld``. The same function, with the same arguments
    /// and events, exists on Linux and Android over the pure Swift mDNS responder.
    ///
    /// The stream emits `.ready(port:)` once the socket listens, `.registered(name:)` once the service is
    /// on the network (the name can differ from `serviceName` after a conflict), and `.newConnection`
    /// for each client. When `until` emits, the service is withdrawn: the stream emits `.unregistered`
    /// and finishes. Cancelling the subscription also stops the listener. Network.framework can also
    /// drop and restore a registration by itself (when the network changes): the stream then reports
    /// `.unregistered` and `.registered(name:)` again, and goes on.
    ///
    /// ```swift
    /// Bonjour.listen(serviceType: "_myapp._tcp", serviceName: "Kitchen", txt: ["v": "1"], until: quit)
    ///     .runReader(BonjourWorld.network(.tcp, queue: .main, runLoop: .main))
    /// ```
    ///
    /// - Parameters:
    ///   - serviceType: The DNS-SD service type, such as `_myapp._tcp`.
    ///   - serviceName: The instance name; `nil` uses the device name.
    ///   - port: The TCP port; 0 lets the system choose, reported by `.ready(port:)`.
    ///   - txt: The TXT record's key/value pairs.
    ///   - stop: Emits once to withdraw the service; the default never does.
    /// - Returns: A `Reader` that needs the ``BonjourWorld`` to listen.
    static func listen(
        serviceType: String,
        serviceName: String? = nil,
        port: UInt16 = 0,
        txt: [String: String] = [:],
        until stop: Publisher<Void, Never> = .empty()
    ) -> Bonjour<BonjourListenEvent, BonjourListenError> {
        Reader { world in
            let listening = Publisher<BonjourListenEvent, BonjourListenError> { continuation async throws(BonjourListenError) in
                switch world.listener(port) {
                case let .failure(error):
                    continuation.fail(.failed(error: error))
                case let .success(listener):
                    listener.service = NWListener.Service(name: serviceName, type: serviceType, domain: nil, txtRecord: NWTXTRecord(txt))
                    let delegate = NWListenerStreamDelegate(listener: listener, queue: world.listenerQueue, continuation: continuation)
                    delegate.start()
                    await continuation.suspendUntilCancelled()
                    delegate.stop()
                }
            }
            return withdrawing(listening, when: stop)
        }
    }
}

/// Ends `events` with `.unregistered` when `stop` emits; finishing cancels the listener upstream,
/// and Network.framework withdraws the service.
private func withdrawing(
    _ events: Publisher<BonjourListenEvent, BonjourListenError>,
    when stop: Publisher<Void, Never>
) -> Publisher<BonjourListenEvent, BonjourListenError> {
    Publisher.merge([
        events.map { ListenStep(event: $0, isLast: false) },
        stop.first().map { ListenStep(event: .unregistered, isLast: true) }.setFailureType(to: BonjourListenError.self),
    ])
    .prefix(through: \.isLast)
    .map(\.event)
}

/// Network.framework's callbacks, turned into stream events. A boundary handler: it holds the listener
/// and the continuation, never state of its own.
private final class NWListenerStreamDelegate: @unchecked Sendable {
    // @unchecked: NWListener is not Sendable; it is only touched from its own queue and start/stop.
    private let listener: NWListener
    private let queue: DispatchQueue

    init(listener: NWListener, queue: DispatchQueue, continuation: Publisher<BonjourListenEvent, BonjourListenError>.Continuation) {
        self.listener = listener
        self.queue = queue

        listener.stateUpdateHandler = { state in
            switch state {
            case .ready: continuation.yield(.ready(port: listener.port?.rawValue))
            case let .failed(error): continuation.fail(BonjourListenError(error))
            case let .waiting(error): continuation.fail(BonjourListenError(error))
            case .cancelled: continuation.finish()
            case .setup: break
            @unknown default: break
            }
        }

        listener.newConnectionHandler = { connection in
            continuation.yield(.newConnection(connection.asBonjourConnection(startOn: queue)))
        }

        listener.serviceRegistrationUpdateHandler = { change in
            switch change {
            case let .add(endpoint): continuation.yield(.registered(name: endpoint.serviceName ?? listener.service?.name ?? ""))
            case .remove: continuation.yield(.unregistered)
            @unknown default: break
            }
        }
    }

    func start() { listener.start(queue: queue) }
    func stop() { listener.cancel() }
}

private extension BonjourListenError {
    init(_ error: NWError) {
        if case let .dns(code) = error, code == kDNSServiceErr_PolicyDenied {
            self = .permissionDenied
        } else {
            self = .failed(error: error)
        }
    }
}

private extension NWEndpoint {
    var serviceName: String? {
        if case let .service(name, _, _, _) = self { name } else { nil }
    }
}
#endif
