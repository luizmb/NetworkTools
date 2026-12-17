// SPDX-License-Identifier: Apache-2.0

import FP
import FPMacros

/// What a sender has sent, for its sender reports (RFC 3550 §6.4.1). Both counts wrap.
@Lenses(init: .public)
public struct RTCPSenderStatistics: Sendable, Hashable {
    /// RTP data packets sent.
    public var packetCount: UInt32 = 0
    /// RTP payload octets sent (no headers, no padding).
    public var octetCount: UInt32 = 0
}

public extension RTCPSenderStatistics {
    /// Counts one sent packet.
    /// - Parameter packet: The packet sent.
    /// - Returns: The step over the statistics.
    static func count(_ packet: RTPPacket) -> Stateful<RTCPSenderStatistics, Void> {
        lens.packetCount.zoom(.modify { $0 &+ 1 })
            *> lens.octetCount.zoom(.modify { $0 &+ UInt32(truncatingIfNeeded: packet.payload.count) })
    }

    /// A sender report from these statistics. The caller supplies the time on both clocks: the
    /// wall clock as NTP, and the same instant on the media clock.
    /// - Parameters:
    ///   - ssrc: The sender's SSRC.
    ///   - time: The wall-clock time of the report.
    ///   - rtpTimestamp: That instant on the RTP media clock.
    ///   - reports: Reception reports to include.
    /// - Returns: The report.
    func senderReport(ssrc: UInt32, at time: NTPTimestamp, rtpTimestamp: UInt32, reports: [RTCPReportBlock] = []) -> RTCPSenderReport {
        RTCPSenderReport(
            ssrc: ssrc,
            ntpTimestamp: time,
            rtpTimestamp: rtpTimestamp,
            packetCount: packetCount,
            octetCount: octetCount,
            reports: reports
        )
    }
}
