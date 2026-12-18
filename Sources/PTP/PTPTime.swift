// SPDX-License-Identifier: Apache-2.0

import FP
import FPMacros
import Hourglass

/// One measurement of a master's clock against the local one.
@Lenses(init: .public)
public struct PTPMeasurement: Sendable, Hashable {
    /// PTP time minus local time: add it to a local reading to get the master's time.
    public var offset: Duration
    /// The one-way network delay, assumed the same both ways. Zero when it isn't measured.
    public var meanPathDelay: Duration
}

/// The offset and delay arithmetic of IEEE 1588 §11.3, as pure functions. `t1` and `t4` are the
/// master's times (Sync sent, Delay_Req received), `t2` and `t3` the local ones (Sync received,
/// Delay_Req sent).
public enum PTPMaths {
    /// A header's correction field (nanoseconds × 2¹⁶) as a duration.
    /// - Parameter scaled: The correction field.
    /// - Returns: The correction.
    public static func correction(_ scaled: Int64) -> Duration {
        // Whole nanoseconds, then the 16-bit fraction of a nanosecond in attoseconds.
        .nanoseconds(scaled >> 16) + Duration(secondsComponent: 0, attosecondsComponent: ((scaled & 0xFFFF) * 1_000_000_000) >> 16)
    }

    /// Offset and mean path delay from a full exchange.
    /// - Parameters:
    ///   - t1: When the master sent the Sync (its time, corrected).
    ///   - t2: When the Sync arrived (local time).
    ///   - t3: When the Delay_Req left (local time).
    ///   - t4: When the master received the Delay_Req (its time, corrected).
    /// - Returns: `offset = ((t1 − t2) + (t4 − t3)) / 2` and `delay = ((t2 − t1) + (t4 − t3)) / 2`.
    public static func measurement(t1: Duration, t2: Duration, t3: Duration, t4: Duration) -> PTPMeasurement {
        PTPMeasurement(offset: ((t1 - t2) + (t4 - t3)) / 2, meanPathDelay: ((t2 - t1) + (t4 - t3)) / 2)
    }

    /// Offset from a Sync alone, given a known path delay (zero when the delay isn't measured,
    /// as AirPlay receivers do).
    /// - Parameters:
    ///   - t1: When the master sent the Sync (its time, corrected).
    ///   - t2: When the Sync arrived (local time).
    ///   - pathDelay: The one-way delay.
    /// - Returns: The measurement.
    public static func measurement(t1: Duration, t2: Duration, pathDelay: Duration) -> PTPMeasurement {
        PTPMeasurement(offset: t1 + pathDelay - t2, meanPathDelay: pathDelay)
    }
}

/// A clock that reads PTP time: a local clock plus a measured offset. Each value is a snapshot of
/// one offset; a session publishes a new one with every measurement.
public struct PTPClock: Clock, Sendable {
    /// A point in PTP time, as a duration since the PTP epoch.
    public struct Instant: InstantProtocol, Sendable, Hashable {
        /// The time since the PTP epoch.
        public var sinceEpoch: Duration

        /// Creates an instant.
        /// - Parameter sinceEpoch: The time since the PTP epoch.
        public init(sinceEpoch: Duration) {
            self.sinceEpoch = sinceEpoch
        }

        public func advanced(by duration: Duration) -> Instant {
            Instant(sinceEpoch: sinceEpoch + duration)
        }

        public func duration(to other: Instant) -> Duration {
            other.sinceEpoch - sinceEpoch
        }

        public static func < (lhs: Instant, rhs: Instant) -> Bool {
            lhs.sinceEpoch < rhs.sinceEpoch
        }
    }

    /// The local clock the offset applies to: the one that stamped the measurements.
    public let local: AnyClock<Duration>
    /// PTP time minus local time.
    public let offset: Duration

    /// Creates the clock.
    /// - Parameters:
    ///   - local: The local clock the offset was measured against.
    ///   - offset: PTP time minus local time.
    public init(local: AnyClock<Duration>, offset: Duration) {
        self.local = local
        self.offset = offset
    }

    public var now: Instant {
        Instant(sinceEpoch: local.now.offset + offset)
    }

    public var minimumResolution: Duration {
        local.minimumResolution
    }

    public func sleep(until deadline: Instant, tolerance: Duration?) async throws {
        try await local.sleep(until: local.now.advanced(by: now.duration(to: deadline)), tolerance: tolerance)
    }

    /// A PTP time as a wire timestamp.
    /// - Parameter instant: The time.
    /// - Returns: The timestamp.
    public static func timestamp(_ instant: Instant) -> PTPTimestamp {
        PTPTimestamp.iso.get(instant.sinceEpoch)
    }
}
