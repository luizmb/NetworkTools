// SPDX-License-Identifier: Apache-2.0

import Foundation
import FP
import Hourglass
import ReactiveConcurrency
import RTP
import Testing
import UDP

private let receiver = UDPEndpoint(host: "192.168.1.20", port: 6_000)
private let anyPort = UDPBinding(host: "0.0.0.0", port: 0, reuseAddress: false, broadcast: false, multicast: nil)
private let ffmpegStart = RTPSenderState(ssrc: 0x1234_5678, payloadType: 0, sequenceNumber: 65_532, timestamp: 3_772_047_243)
private let ffmpegMedia = ffmpegPCMU.map { RTPMedia(payload: Array($0.dropFirst(12)), frames: 40) }

// A socket that records what it sends and when its `receive` subscription ends (the socket closing).
// Test double shared between the session's tasks; all state is guarded by `lock`.
private final class FakeSocket: @unchecked Sendable {
    private let lock = NSLock()
    private var datagrams: [Datagram] = []
    private var isClosed = false
    private let sendsFail: Bool

    init(sendsFail: Bool = false) {
        self.sendsFail = sendsFail
    }

    var sent: [Datagram] { lock.withLock { datagrams } }
    var closed: Bool { lock.withLock { isClosed } }

    var transport: UDPTransport {
        UDPTransport { binding in
            .just(UDPSocket(
                localPort: binding.port,
                receive: Publisher { _ async throws(UDPError) in
                    for await _ in AsyncStream<Int> { _ in } {}
                    self.lock.withLock { self.isClosed = true }
                },
                send: { datagram in
                    guard !self.sendsFail else { return .fail(.sendFailed("host unreachable")) }
                    self.lock.withLock { self.datagrams.append(datagram) }
                    return .just(())
                },
                close: { .just(()) }
            ))
        }
    }

    /// Waits up to a second for the socket to close; cancellation reaches it asynchronously.
    func waitUntilClosed() async -> Bool {
        for _ in 0..<100 where !closed {
            try? await Task.sleep(for: .milliseconds(10))
        }
        return closed
    }
}

private func send(
    _ media: [RTPMedia],
    start: RTPSenderState = ffmpegStart,
    pacing: RTPPacing? = nil,
    over socket: FakeSocket,
    clock: AnyClock<Duration> = TestClock().eraseToAnyClock()
) async -> Result<[Either<RTPSendDiagnostic, RTPPacket>], RTPSendError>? {
    await RTPSession.send(Publisher.sequence(media), to: receiver, binding: anyPort, start: start, pacing: pacing)
        .runReader(RTPWorld(transport: socket.transport, clock: clock))
        .collect()
        .firstResultTask()
        .run()
}

@Suite struct RTPSessionTests {
    @Test func sendsTheFFmpegStreamThenCloses() async {
        let socket = FakeSocket()
        let result = await send(ffmpegMedia, over: socket)
        #expect(result.map { $0.map { $0.compactMap(\.right).count } } == .success(10))
        #expect(socket.sent.map(\.payload) == ffmpegPCMU)
        #expect(socket.sent.allSatisfy { $0.remote == receiver })
        #expect(await socket.waitUntilClosed())
    }

    /// `ImmediateClock` jumps to each deadline, so its time ends at the last packet's media time:
    /// nine packets of 40 frames at 8 kHz, 45 ms.
    @Test func pacingWaitsForEachPacketsMediaTime() async {
        let socket = FakeSocket()
        let clock = ImmediateClock().eraseToAnyClock()
        let result = await send(ffmpegMedia, pacing: RTPPacing(clockRate: 8_000), over: socket, clock: clock)
        #expect(result.map { $0.map(\.count) } == .success(10))
        #expect(clock.now.offset == .milliseconds(45))
        #expect(socket.sent.map(\.payload) == ffmpegPCMU)
    }

    @Test func failedSendsAreDiagnosticsAndTheStreamGoesOn() async {
        let socket = FakeSocket(sendsFail: true)
        let result = await send(Array(ffmpegMedia.prefix(3)), over: socket)
        let diagnostics = ((try? result?.get()) ?? []).compactMap(\.left)
        #expect(diagnostics.count == 3)
        #expect(diagnostics.allSatisfy { if case .sendFailed(_, .sendFailed("host unreachable")) = $0 { true } else { false } })
    }

    @Test func unencodablePacketsAreDiagnostics() async {
        let socket = FakeSocket()
        let result = await send(Array(ffmpegMedia.prefix(2)), start: ffmpegStart.with(payloadType: 200), over: socket)
        let diagnostics = ((try? result?.get()) ?? []).compactMap(\.left)
        #expect(diagnostics.count == 2)
        #expect(diagnostics.allSatisfy { if case .unencodable(_, .payloadTypeOutOfRange(200)) = $0 { true } else { false } })
        #expect(socket.sent.isEmpty)
    }

    @Test func cancellingClosesTheSocket() async {
        let socket = FakeSocket()
        let first = await RTPSession.send(Publisher.sequence(ffmpegMedia), to: receiver, binding: anyPort, start: ffmpegStart, pacing: nil)
            .runReader(RTPWorld(transport: socket.transport, clock: TestClock().eraseToAnyClock()))
            .first()
            .firstResultTask()
            .run()
        #expect(first.map { $0.map { $0.right?.sequenceNumber } } == .success(65_532))
        #expect(await socket.waitUntilClosed())
    }

    @Test func bindFailureEndsTheStream() async {
        let result = await RTPSession.send(Publisher.sequence(ffmpegMedia), to: receiver, binding: anyPort, start: ffmpegStart, pacing: nil)
            .runReader(RTPWorld(transport: .unavailable, clock: TestClock().eraseToAnyClock()))
            .firstResultTask()
            .run()
        #expect(result == .failure(.transport(.bindFailed("this runtime does not open UDP sockets"))))
    }

    @Test func pacingOffsets() {
        let pacing = RTPPacing(clockRate: 44_100)
        #expect(pacing.offset(afterFrames: 0) == .zero)
        #expect(pacing.offset(afterFrames: 44_100) == .seconds(1))
        #expect(pacing.offset(afterFrames: 352) == .nanoseconds(7_981_859))
        #expect(pacing.offset(afterFrames: 44_100 * 3_600 * 24 + 352) == .seconds(86_400) + .nanoseconds(7_981_859))
        #expect(RTPPacing(clockRate: 0).offset(afterFrames: 1_000) == .zero)
    }
}
