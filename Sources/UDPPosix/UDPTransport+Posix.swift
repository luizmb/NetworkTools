// SPDX-License-Identifier: Apache-2.0

#if canImport(Darwin) || canImport(Glibc) || canImport(Musl) || canImport(Android)
import CUDPPosix
import Dispatch
import FP
import Hourglass
import ReactiveConcurrency
import UDP
#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#elseif canImport(Android)
import Android
#endif

/// The effects the POSIX UDP transport needs, supplied at the application's boundary through `Reader`.
public struct UDPPosixWorld: Sendable {
    /// Where each socket's reads are handled: a dispatch source on this queue wakes when datagrams
    /// are waiting, so no thread blocks. The application owns it.
    public let queue: DispatchQueue
    /// Stamps a received datagram (`DatagramTimestamp.clock(_:)`) on the rare system that gives
    /// no kernel timestamp for it.
    public let clock: AnyClock<Duration>

    /// Creates a world.
    /// - Parameters:
    ///   - queue: Where reads are handled.
    ///   - clock: The fallback clock for datagrams the kernel didn't stamp.
    public init(queue: DispatchQueue, clock: AnyClock<Duration>) {
        self.queue = queue
        self.clock = clock
    }
}

public extension UDPTransport {
    /// UDP over plain POSIX sockets (Apple platforms, Linux, Android), with **kernel receive
    /// timestamps**: every received datagram carries `DatagramTimestamp.kernel(sinceEpoch:)`,
    /// taken as it arrived (`SO_TIMESTAMPNS` on Linux and Android, `SO_TIMESTAMP` on Apple
    /// platforms, which has microsecond resolution). Use it where arrival time matters, such as
    /// PTP's event port; `UDPNIO` otherwise.
    ///
    /// Every subscription to `bind` opens a new socket. Inbound datagrams are buffered from the
    /// moment it is bound, keeping the newest `UDPSocket.bufferLimit`.
    ///
    /// ```swift
    /// let world = UDPPosixWorld(queue: DispatchQueue(label: "udp"), clock: ContinuousClock().eraseToAnyClock())
    /// let udp = UDPTransport.posix.run(world)
    /// ```
    static var posix: Reader<UDPPosixWorld, UDPTransport> {
        Reader { world in
            UDPTransport { binding in
                .future { () async -> Result<UDPSocket, UDPError> in
                    openSocket(binding, world: world)
                }
            }
        }
    }
}

private func openSocket(_ binding: UDPBinding, world: UDPPosixWorld) -> Result<UDPSocket, UDPError> {
    let descriptor = cudpposix_open(binding.host, binding.port, binding.reuseAddress ? 1 : 0, binding.broadcast ? 1 : 0)
    guard descriptor >= 0 else { return .failure(.bindFailed(message(descriptor))) }
    switch configureMulticast(binding.multicast, descriptor: descriptor) {
    case .success:
        return .success(udpSocket(descriptor, world: world))
    case let .failure(error):
        _ = cudpposix_close(descriptor)
        return .failure(error)
    }
}

private func configureMulticast(_ multicast: UDPMulticast?, descriptor: Int32) -> Result<Void, UDPError> {
    guard let multicast else { return .success(()) }
    let statuses = [cudpposix_set_multicast(descriptor, multicast.ttl, multicast.loopback ? 1 : 0)]
        + (multicast.interface.map { [cudpposix_set_multicast_interface(descriptor, $0)] } ?? [])
        + multicast.groups.map { cudpposix_join(descriptor, $0, multicast.interface) }
    return statuses.first { $0 < 0 }.map { .failure(.joinFailed(message($0))) } ?? .success(())
}

private func udpSocket(_ descriptor: Int32, world: UDPPosixWorld) -> UDPSocket {
    let (inbound, sink) = AsyncStream<Result<Datagram, UDPError>>.makeStream(bufferingPolicy: .bufferingNewest(UDPSocket.bufferLimit))
    let reads = ReadSource(descriptor: descriptor, queue: world.queue)
    reads.start(
        onReadable: { drain(descriptor, clock: world.clock, into: sink, stop: reads.stop) },
        onStop: {
            _ = cudpposix_close(descriptor)
            sink.finish()
        }
    )
    return UDPSocket(
        localPort: UInt16(exactly: cudpposix_local_port(descriptor)) ?? 0,
        receive: Publisher<Datagram, UDPError> { continuation async throws(UDPError) in
            await withTaskCancellationHandler {
                for await event in inbound {
                    switch event {
                    case let .success(datagram): continuation.yield(datagram)
                    case let .failure(error): return continuation.fail(error)
                    }
                }
                continuation.finish()
            } onCancel: {
                reads.stop()
            }
        },
        send: { datagram in
            .future { () async -> Result<Void, UDPError> in
                let sent = cudpposix_send(descriptor, datagram.payload, datagram.payload.count, datagram.remote.host, datagram.remote.port)
                return sent < 0 ? .failure(.sendFailed(message(Int32(truncatingIfNeeded: sent)))) : .success(())
            }
        },
        sendAll: { datagrams in
            .future { () async -> Result<Void, UDPError> in
                let failed = datagrams.lazy
                    .map { cudpposix_send(descriptor, $0.payload, $0.payload.count, $0.remote.host, $0.remote.port) }
                    .first { $0 < 0 }
                return failed.map { .failure(.sendFailed(message(Int32(truncatingIfNeeded: $0)))) } ?? .success(())
            }
        },
        close: {
            Publisher<Void, Never> { continuation async throws(Never) in
                reads.stop()
                continuation.yield(())
            }
        }
    )
}

/// Reads every waiting datagram, until the socket would block.
private func drain(
    _ descriptor: Int32,
    clock: AnyClock<Duration>,
    into sink: AsyncStream<Result<Datagram, UDPError>>.Continuation,
    stop: () -> Void
) {
    var waiting = true
    while waiting {
        switch receive(descriptor, clock: clock) {
        case let .success(datagram?):
            sink.yield(.success(datagram))
        case .success(nil):
            waiting = false
        case let .failure(error):
            sink.yield(.failure(error))
            stop()
            waiting = false
        }
    }
}

/// One datagram, `nil` when none is waiting.
private func receive(_ descriptor: Int32, clock: AnyClock<Duration>) -> Result<Datagram?, UDPError> {
    var payload = [UInt8](repeating: 0, count: 65_536)
    var host = [CChar](repeating: 0, count: 64)
    var port: UInt16 = 0
    var seconds: Int64 = 0
    var nanoseconds: Int64 = 0
    var stamped: Int32 = 0
    let count = cudpposix_receive(
        descriptor, &payload, payload.count, &host, host.count, &port, &seconds, &nanoseconds, &stamped
    )
    if count == -Int(EAGAIN) || count == -Int(EWOULDBLOCK) {
        return .success(nil)
    }
    guard count >= 0 else { return .failure(.receiveFailed(message(Int32(truncatingIfNeeded: count)))) }
    let arrived: DatagramTimestamp = stamped == 1
        ? .kernel(sinceEpoch: .seconds(seconds) + .nanoseconds(nanoseconds))
        : .clock(clock.now.offset)
    let address = String(host.prefix { $0 != 0 }.map { Character(Unicode.Scalar(UInt8(bitPattern: $0))) })
    let remote = UDPEndpoint(host: address, port: port)
    return .success(Datagram(remote: remote, payload: Array(payload.prefix(count)), receivedAt: arrived))
}

/// The system's description of a `-errno` status.
private func message(_ status: Int32) -> String {
    String(cString: strerror(-status))
}

/// A dispatch read source on one socket. Dispatch sources are thread-safe (`cancel` may be called
/// from any thread, any number of times), which `@unchecked Sendable` states for the wrapper.
private final class ReadSource: @unchecked Sendable {
    private let source: any DispatchSourceRead

    init(descriptor: Int32, queue: DispatchQueue) {
        source = DispatchSource.makeReadSource(fileDescriptor: descriptor, queue: queue)
    }

    /// Starts watching: `onReadable` runs on the queue when datagrams are waiting, `onStop` once
    /// after ``stop()``, where the descriptor may be closed.
    func start(onReadable: @escaping @Sendable () -> Void, onStop: @escaping @Sendable () -> Void) {
        source.setEventHandler(handler: onReadable)
        source.setCancelHandler(handler: onStop)
        source.activate()
    }

    /// Stops watching; the source's cancel handler then closes the socket.
    @Sendable func stop() {
        source.cancel()
    }
}
#endif
