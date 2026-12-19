// SPDX-License-Identifier: Apache-2.0

import FP
import FPMacros

/// What a receiver has seen from one source, for the report blocks of its receiver and sender reports
/// (RFC 3550 §6.4.1). Sequence tracking follows appendix A.1, loss A.3 and jitter A.8.
///
/// Keep one per SSRC. Feed every RTP packet from that source to ``received(_:arrival:)`` and every
/// sender report from it to ``senderReport(_:arrival:)``; build a block with
/// ``reportBlock(ssrc:at:)`` when a report is due. All times are supplied by the caller: nothing here
/// reads a clock.
@Lenses(init: .public)
public struct RTCPReceiverStatistics: Sendable, Hashable {
    /// Whether any packet has been seen from the source.
    public var started = false
    /// Sequential packets still needed before the source counts as valid (A.1's `probation`).
    public var probation = 0
    /// The highest sequence number seen.
    public var maxSequence: UInt16 = 0
    /// Sequence-number wraparounds, shifted by 16 bits (A.1's `cycles`).
    public var cycles: UInt32 = 0
    /// The first sequence number of the current run (A.1's `base_seq`).
    public var baseSequence: UInt32 = 0
    /// The sequence number that, arriving next, means the source restarted (A.1's `bad_seq`).
    public var badSequence: UInt32 = RTCPReceiverStatistics.sequenceModulus + 1
    /// Valid packets received.
    public var receivedCount: UInt32 = 0
    /// `expected` when the last report block was made.
    public var expectedPrior: UInt32 = 0
    /// `receivedCount` when the last report block was made.
    public var receivedPrior: UInt32 = 0
    /// The last packet's relative transit time (arrival minus RTP timestamp), in media-clock units, wrapping
    /// like RTP timestamps; `nil` before the first valid packet.
    public var transit: UInt32?
    /// Interarrival jitter, in media-clock units scaled by 16 (A.8 keeps it that way to stay in integers).
    public var scaledJitter: UInt32 = 0
    /// The middle 32 bits of the last sender report's NTP time (LSR); 0 before any.
    public var lastSenderReport: UInt32 = 0
    /// When the last sender report arrived, on the caller's clock; `nil` before any.
    public var lastSenderReportArrival: Duration?
}

public extension RTCPReceiverStatistics {
    /// Sequential packets a new source must send before it counts (A.1's `MIN_SEQUENTIAL`).
    static let minimumSequential = 2
    /// The largest forward jump taken as loss rather than a restart (A.1's `MAX_DROPOUT`).
    static let maximumDropout: UInt16 = 3_000
    /// The largest backward jump taken as reordering rather than a restart (A.1's `MAX_MISORDER`).
    static let maximumMisorder: UInt32 = 100
    /// Sequence numbers wrap at 2¹⁶ (A.1's `RTP_SEQ_MOD`).
    static let sequenceModulus: UInt32 = 1 << 16

    /// Counts one RTP packet from the source and updates the jitter.
    ///
    /// A new source is on probation until ``minimumSequential`` packets arrive in sequence; packets
    /// during probation, and the first of a jump too large to be loss, are not counted.
    /// - Parameters:
    ///   - packet: The packet received.
    ///   - arrival: When it arrived, on the source's media clock (see ``mediaTime(_:clockRate:)``).
    /// - Returns: The step; its value says whether the packet was counted.
    static func received(_ packet: RTPPacket, arrival: UInt32) -> Stateful<RTCPReceiverStatistics, Bool> {
        Stateful { state in
            let valid = state.updateSequence(packet.sequenceNumber)
            if valid { state.updateJitter(timestamp: packet.timestamp, arrival: arrival) }
            return valid
        }
    }

    /// Notes a sender report from the source, for the LSR and DLSR fields of the next report block.
    /// - Parameters:
    ///   - report: The sender report.
    ///   - arrival: When it arrived, on the caller's clock.
    /// - Returns: The step.
    static func senderReport(_ report: RTCPSenderReport, arrival: Duration) -> Stateful<RTCPReceiverStatistics, Void> {
        lens.lastSenderReport.zoom(.put(report.ntpTimestamp.middle32))
            *> lens.lastSenderReportArrival.zoom(.put(arrival))
    }

    /// The report block for the source, and the start of a new reporting interval.
    ///
    /// Fraction lost covers the packets since the previous block; cumulative loss, the highest
    /// sequence number and jitter cover the whole session.
    /// - Parameters:
    ///   - ssrc: The source's SSRC.
    ///   - now: The time, on the same clock as ``senderReport(_:arrival:)``'s arrivals.
    /// - Returns: The step; its value is the block.
    static func reportBlock(ssrc: UInt32, at now: Duration) -> Stateful<RTCPReceiverStatistics, RTCPReportBlock> {
        Stateful { state in
            let expected = state.expected
            let expectedInterval = expected &- state.expectedPrior
            let receivedInterval = state.receivedCount &- state.receivedPrior
            state.expectedPrior = expected
            state.receivedPrior = state.receivedCount
            let lostInterval = Int64(expectedInterval) - Int64(receivedInterval)
            let fraction = expectedInterval == 0 || lostInterval <= 0 ? 0 : (lostInterval << 8) / Int64(expectedInterval)
            return RTCPReportBlock(
                ssrc: ssrc,
                fractionLost: UInt8(clamping: fraction),
                cumulativeLost: state.cumulativeLost,
                extendedHighestSequence: state.extendedMaxSequence,
                jitter: state.scaledJitter >> 4,
                lastSenderReport: state.lastSenderReport,
                delaySinceLastSenderReport: state.lastSenderReportArrival.map { delay(now - $0) } ?? 0
            )
        }
    }

    /// A time on a media clock of `clockRate` ticks per second, wrapping at 2³² like RTP timestamps.
    /// - Parameters:
    ///   - time: The time, on any clock.
    ///   - clockRate: The media clock's rate (e.g. 44 100 or 90 000).
    /// - Returns: The time in media-clock ticks.
    static func mediaTime(_ time: Duration, clockRate: UInt32) -> UInt32 {
        let (seconds, attoseconds) = time.components
        let whole = UInt64(truncatingIfNeeded: seconds) &* UInt64(clockRate)
        let part = UInt64(attoseconds / 1_000_000_000) &* UInt64(clockRate) / 1_000_000_000
        return UInt32(truncatingIfNeeded: whole &+ part)
    }

    /// The highest sequence number seen, extended with the wraparound count.
    var extendedMaxSequence: UInt32 {
        cycles &+ UInt32(maxSequence)
    }

    /// Packets expected so far (A.3).
    var expected: UInt32 {
        started ? extendedMaxSequence &- baseSequence &+ 1 : 0
    }

    /// Packets lost so far, clamped to the report block's 24-bit signed field (A.3). Duplicates can make it negative.
    var cumulativeLost: Int32 {
        Int32(clamping: min(max(Int64(expected) - Int64(receivedCount), -0x80_0000), 0x7F_FFFF))
    }
}

extension RTCPReceiverStatistics {
    /// A.1's `update_seq`, with the first packet's `init_seq` and probation.
    mutating func updateSequence(_ sequence: UInt16) -> Bool {
        guard started else {
            restart(at: sequence)
            maxSequence = sequence &- 1
            probation = Self.minimumSequential
            started = true
            return updateSequence(sequence)
        }
        let delta = sequence &- maxSequence
        if probation > 0 {
            guard sequence == maxSequence &+ 1 else {
                probation = Self.minimumSequential - 1
                maxSequence = sequence
                return false
            }
            probation -= 1
            maxSequence = sequence
            guard probation == 0 else { return false }
            restart(at: sequence)
        } else if delta < Self.maximumDropout {
            if sequence < maxSequence { cycles &+= Self.sequenceModulus }
            maxSequence = sequence
        } else if UInt32(delta) <= Self.sequenceModulus - Self.maximumMisorder {
            guard UInt32(sequence) == badSequence else {
                badSequence = (UInt32(sequence) + 1) & (Self.sequenceModulus - 1)
                return false
            }
            restart(at: sequence)
        }
        receivedCount &+= 1
        return true
    }

    /// A.1's `init_seq`: a fresh run starting at `sequence`.
    mutating func restart(at sequence: UInt16) {
        baseSequence = UInt32(sequence)
        maxSequence = sequence
        badSequence = Self.sequenceModulus + 1
        cycles = 0
        receivedCount = 0
        receivedPrior = 0
        expectedPrior = 0
    }

    /// A.8's jitter estimate, `J += (|D| - J) / 16`, kept scaled by 16.
    mutating func updateJitter(timestamp: UInt32, arrival: UInt32) {
        let current = arrival &- timestamp
        defer { transit = current }
        guard let previous = transit else { return }
        let difference = Int32(bitPattern: current &- previous).magnitude
        scaledJitter = scaledJitter &+ difference &- ((scaledJitter &+ 8) >> 4)
    }

    /// A delay in the report block's units of 1/65 536 s, clamped to 32 bits.
    static func delay(_ duration: Duration) -> UInt32 {
        let (seconds, attoseconds) = duration.components
        guard seconds >= 0 else { return 0 }
        let units = (Int64(seconds) << 16) + Int64(attoseconds / 1_000_000_000) * 65_536 / 1_000_000_000
        return UInt32(clamping: units)
    }
}
