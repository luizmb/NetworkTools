// SPDX-License-Identifier: Apache-2.0

import FP
import FPMacros
import Hourglass
import ReactiveConcurrency
import UDP

/// What an RTP sender needs from outside: a UDP transport and a clock (for pacing).
public struct RTPWorld: Sendable {
    /// Opens the socket.
    public let transport: UDPTransport
    /// The clock pacing runs on.
    public let clock: AnyClock<Duration>

    /// Creates a world.
    /// - Parameters:
    ///   - transport: Opens the socket.
    ///   - clock: The clock pacing runs on.
    public init(transport: UDPTransport, clock: AnyClock<Duration>) {
        self.transport = transport
        self.clock = clock
    }
}

/// One payload to send, and how much media time it covers.
@Lenses(init: .public)
public struct RTPMedia: Sendable, Hashable {
    /// The packet's payload.
    public var payload: [UInt8]
    /// The sampling periods it covers (the timestamp moves on by this much).
    public var frames: UInt32
    /// The marker bit.
    public var marker: Bool = false
}

/// Sends each packet no earlier than its media time: the frames sent before it, at `clockRate`,
/// after the first packet. Without pacing, packets go out as fast as the media arrives.
public struct RTPPacing: Sendable, Hashable {
    /// The payload's clock rate in frames per second (e.g. 44_100).
    public let clockRate: UInt32

    /// Creates a pacing.
    /// - Parameter clockRate: The payload's clock rate in frames per second.
    public init(clockRate: UInt32) {
        self.clockRate = clockRate
    }

    /// How long after the first packet a packet is due.
    /// - Parameter frames: The frames sent before it.
    /// - Returns: The offset; zero for a clock rate of 0.
    public func offset(afterFrames frames: UInt64) -> Duration {
        clockRate == 0 ? .zero
            : .seconds(Int64(frames / UInt64(clockRate)))
            + .nanoseconds(Int64((frames % UInt64(clockRate)) * 1_000_000_000 / UInt64(clockRate)))
    }
}

/// A problem with one packet that does not stop the stream.
public enum RTPSendDiagnostic: Error, Sendable, Hashable {
    /// The packet could not be encoded, so it was not sent.
    case unencodable(RTPPacket, RTPEncodingError)
    /// The packet was encoded but the socket refused it.
    case sendFailed(RTPPacket, UDPError)
}

/// Why an RTP send stream ended.
public enum RTPSendError: Error, Sendable, Hashable {
    /// The socket could not be opened, or failed.
    case transport(UDPError)
}

/// Sends RTP over UDP.
public enum RTPSession {
    /// Sends every media chunk as the next packet of one RTP stream.
    ///
    /// The socket opens on subscription and closes when the media finishes or the subscription is
    /// cancelled. Packets go out in order; with `pacing`, each waits for its media time.
    /// - Parameters:
    ///   - media: The payloads, in order.
    ///   - destination: Where packets go.
    ///   - binding: The local socket (e.g. port 0 for any).
    ///   - start: The first packet's SSRC, payload type, sequence number and timestamp; see
    ///     ``RTPSenderState/random(payloadType:)``.
    ///   - pacing: Real-time pacing, or `nil` to send as fast as media arrives.
    /// - Returns: Each packet once sent, or a diagnostic for one that wasn't, waiting for a world.
    public static func send(
        _ media: Publisher<RTPMedia, Never>,
        to destination: UDPEndpoint,
        binding: UDPBinding,
        start: RTPSenderState,
        pacing: RTPPacing?
    ) -> Reader<RTPWorld, Publisher<Either<RTPSendDiagnostic, RTPPacket>, RTPSendError>> {
        Reader { world in
            world.transport.bind(binding)
                .mapError(RTPSendError.transport)
                .flatMap { socket in
                    now(world.clock)
                        .setFailureType(to: RTPSendError.self)
                        .flatMap { startedAt in
                            let sending = media
                                .scan(Scheduled(progress: RTPSendProgress(sender: start, framesSent: 0))) { previous, media in
                                    Scheduled(schedule(media).runStateful(previous.progress))
                                }
                                .compactMap(\.packet)
                                .setFailureType(to: RTPSendError.self)
                                .flatMap(maxPublishers: 1) { scheduled in
                                    wait(until: startedAt + (pacing?.offset(afterFrames: scheduled.dueFrames) ?? .zero), on: world.clock)
                                        .flatMap { _ in transmit(scheduled.packet, to: destination, on: socket) }
                                        .setFailureType(to: RTPSendError.self)
                                }
                            return open(socket, while: sending)
                        }
                }
        }
    }

    /// The next packet and the frames sent before it, then the progress moved past it.
    /// - Parameter media: The chunk to send.
    /// - Returns: The scheduled packet, as a step over the send progress.
    static func schedule(_ media: RTPMedia) -> Stateful<RTPSendProgress, ScheduledPacket> {
        RTPSendProgress.lens.sender.zoom(RTPSender.next(media.payload, frames: media.frames, marker: media.marker))
            >>- { packet in
                Stateful<RTPSendProgress, ScheduledPacket>.gets { ScheduledPacket(packet: packet, dueFrames: $0.framesSent) }
                    <* RTPSendProgress.lens.framesSent.zoom(.modify { $0 + UInt64(media.frames) })
            }
    }

    /// Encodes and sends one packet; failures become diagnostics.
    private static func transmit(
        _ packet: RTPPacket,
        to destination: UDPEndpoint,
        on socket: UDPSocket
    ) -> Publisher<Either<RTPSendDiagnostic, RTPPacket>, Never> {
        switch RTPCodec.encoder.run(packet) {
        case let .success(bytes):
            socket.send(Datagram(remote: destination, payload: bytes))
                .map { Either.right(packet) }
                .catch { .just(.left(.sendFailed(packet, $0))) }
        case let .failure(error):
            .just(.left(.unencodable(packet, error)))
        }
    }

    /// Keeps the socket open while `stream` runs: the socket lives as long as its `receive`
    /// subscription, which ends when `stream` finishes or is cancelled. Inbound datagrams are
    /// ignored.
    private static func open<A: Sendable>(
        _ socket: UDPSocket,
        while stream: Publisher<A, RTPSendError>
    ) -> Publisher<A, RTPSendError> {
        Publisher<A?, RTPSendError>.merge([
            stream.map(Optional.some).append(nil),
            socket.receive.mapError(RTPSendError.transport).compactMap { _ in A??.none },
        ])
        .prefix { $0 != nil }
        .compactMap { $0 }
    }

    /// Emits once `deadline` (as an offset on `clock`) has passed.
    private static func wait(until deadline: Duration, on clock: AnyClock<Duration>) -> Publisher<Void, Never> {
        now(clock).flatMap { current in Publisher.just(()).delay(for: max(.zero, deadline - current), clock: clock) }
    }

    /// The clock, read when subscribed.
    private static func now(_ clock: AnyClock<Duration>) -> Publisher<Duration, Never> {
        Publisher { continuation in continuation.yield(clock.now.offset) }
    }
}

/// How far a send stream has got: the sender state and the media time sent so far.
@Lenses
struct RTPSendProgress: Sendable, Hashable {
    var sender: RTPSenderState
    var framesSent: UInt64
}

/// A packet and the frames sent before it, which say when it is due.
struct ScheduledPacket: Sendable, Hashable {
    let packet: RTPPacket
    let dueFrames: UInt64
}

/// The scan's accumulator: the progress after a chunk and the packet it produced.
private struct Scheduled: Sendable {
    let progress: RTPSendProgress
    let packet: ScheduledPacket?

    init(progress: RTPSendProgress) {
        self.progress = progress
        packet = nil
    }

    init(_ step: (ScheduledPacket, RTPSendProgress)) {
        progress = step.1
        packet = step.0
    }
}
