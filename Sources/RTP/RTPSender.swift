// SPDX-License-Identifier: Apache-2.0

import FP
import FPMacros

/// Where a sender is in its RTP stream: the fields of the next packet it sends.
@Lenses(init: .public)
public struct RTPSenderState: Sendable, Hashable {
    /// The synchronization source of every packet.
    public var ssrc: UInt32
    /// The payload type of every packet.
    public var payloadType: UInt8
    /// The next packet's sequence number.
    public var sequenceNumber: UInt16
    /// The next packet's timestamp.
    public var timestamp: UInt32
}

public extension RTPSenderState {
    /// A random starting point, as RFC 3550 asks for (§5.1: random initial sequence number and
    /// timestamp; §8: random SSRC). The randomness is a `Gen`, run against the generator the
    /// application supplies at its boundary; a seeded generator replays the same stream.
    /// - Parameter payloadType: The stream's payload type.
    /// - Returns: The state generator.
    static func random<R: RandomNumberGenerator & Sendable>(payloadType: UInt8) -> Gen<R, RTPSenderState> {
        let word = Gen<R, UInt64>.uint64()
        return Gen.pure(curried(payloadType))
            <*> word.map(UInt32.init(truncatingIfNeeded:))
            <*> word.map(UInt16.init(truncatingIfNeeded:))
            <*> word.map(UInt32.init(truncatingIfNeeded:))
    }

    /// The state from its payload type, then SSRC, sequence number and timestamp.
    internal static func curried(
        _ payloadType: UInt8
    ) -> @Sendable (UInt32) -> @Sendable (UInt16) -> @Sendable (UInt32) -> RTPSenderState {
        { ssrc in
            { sequenceNumber in
                { timestamp in RTPSenderState(ssrc: ssrc, payloadType: payloadType, sequenceNumber: sequenceNumber, timestamp: timestamp) }
            }
        }
    }
}

/// An RTP sender as a pure state machine over ``RTPSenderState``.
public enum RTPSender {
    /// The next packet, then the state moved past it: the sequence number by one and the timestamp
    /// by `frames`. Both wrap around.
    /// - Parameters:
    ///   - payload: The packet's payload.
    ///   - frames: How many sampling periods the payload covers (e.g. 352 frames of ALAC audio).
    ///   - marker: The marker bit.
    /// - Returns: The packet, as a state step.
    public static func next(_ payload: [UInt8], frames: UInt32, marker: Bool = false) -> Stateful<RTPSenderState, RTPPacket> {
        Stateful<RTPSenderState, RTPPacket>.gets { state in
            RTPPacket(
                marker: marker,
                payloadType: state.payloadType,
                sequenceNumber: state.sequenceNumber,
                timestamp: state.timestamp,
                ssrc: state.ssrc,
                payload: payload
            )
        }
            <* RTPSenderState.lens.sequenceNumber.zoom(.modify { $0 &+ 1 })
            <* skip(frames: frames)
    }

    /// Moves the timestamp on without sending, for media that is not sent (RFC 3550 §5.1: the
    /// timestamp keeps counting through silence that is suppressed).
    /// - Parameter frames: The sampling periods skipped.
    /// - Returns: The state step.
    public static func skip(frames: UInt32) -> Stateful<RTPSenderState, Void> {
        RTPSenderState.lens.timestamp.zoom(.modify { $0 &+ frames })
    }
}

/// Comparisons of wrapping sequence numbers and timestamps (serial number arithmetic, RFC 1982):
/// the shorter way round the circle wins.
public enum RTPSerial {
    /// The signed distance from `a` to `b`: positive when `b` comes after `a`. Exactly half the
    /// circle away counts as before.
    /// - Parameters:
    ///   - a: The reference sequence number.
    ///   - b: The sequence number to place.
    /// - Returns: The distance, in -32768...32767.
    public static func distance(from a: UInt16, to b: UInt16) -> Int {
        Int(Int16(bitPattern: b &- a))
    }

    /// The signed distance from `a` to `b`: positive when `b` comes after `a`. Exactly half the
    /// circle away counts as before.
    /// - Parameters:
    ///   - a: The reference timestamp.
    ///   - b: The timestamp to place.
    /// - Returns: The distance, in -2³¹...2³¹−1.
    public static func distance(from a: UInt32, to b: UInt32) -> Int {
        Int(Int32(bitPattern: b &- a))
    }

    /// Whether `a` comes after `b`.
    /// - Parameters:
    ///   - a: A sequence number.
    ///   - b: The sequence number to compare against.
    /// - Returns: `true` when `a` is ahead of `b` the shorter way round.
    public static func isNewer(_ a: UInt16, than b: UInt16) -> Bool {
        distance(from: b, to: a) > 0
    }

    /// Whether `a` comes after `b`.
    /// - Parameters:
    ///   - a: A timestamp.
    ///   - b: The timestamp to compare against.
    /// - Returns: `true` when `a` is ahead of `b` the shorter way round.
    public static func isNewer(_ a: UInt32, than b: UInt32) -> Bool {
        distance(from: b, to: a) > 0
    }
}
