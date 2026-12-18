// SPDX-License-Identifier: Apache-2.0

import Core
import FP

/// Reads and writes PTP (IEEE 1588-2008, version 2) messages.
public enum PTPCodec {
    /// Decodes one message: the whole UDP payload of a datagram on port 319 or 320. Bytes after the
    /// header's message length are ignored.
    public static let decoder = Convert<[UInt8], PTPMessage, PTPDecodingError> { bytes in
        PTPWire.message.parse(bytes[...]).map(\.value)
    }

    /// Encodes one message; the header's length and control field come from the body.
    public static let encoder: PTPEncoder<PTPMessage> = PTPWriter.message

    /// Reads the TLVs in a message's ``PTPMessage/suffix``.
    public static let tlvs = Convert<[UInt8], [PTPTLV], PTPDecodingError> { bytes in
        PTPWire.tlvs.parse(bytes[...]).map(\.value)
    }

    /// Writes TLVs, to put in a message's ``PTPMessage/suffix``.
    public static let tlvEncoder: PTPEncoder<[PTPTLV]> = ByteEncoders.many(PTPWriter.tlv)

    /// A byte ↔ its two 4-bit halves, as the header's first two bytes hold them.
    public static let nibbles: Iso<UInt8, Nibbles> = CoreFP.iso(
        get: { Nibbles(high: $0 >> 4, low: $0 & 0x0F) },
        reverseGet: { ($0.high & 0x0F) << 4 | $0.low & 0x0F }
    )

    /// The 6-byte seconds and 4-byte nanoseconds of a timestamp ↔ the timestamp.
    public static let timestampFields: Iso<TimestampFields, PTPTimestamp> = CoreFP.iso(
        get: { PTPTimestamp(seconds: UInt64($0.secondsHigh) << 32 | UInt64($0.secondsLow), nanoseconds: $0.nanoseconds) },
        reverseGet: {
            TimestampFields(
                secondsHigh: UInt16(truncatingIfNeeded: $0.seconds >> 32),
                secondsLow: UInt32(truncatingIfNeeded: $0.seconds),
                nanoseconds: $0.nanoseconds
            )
        }
    )
}

/// The two 4-bit halves of a byte.
public struct Nibbles: Sendable, Hashable {
    /// The four most significant bits.
    public let high: UInt8
    /// The four least significant bits.
    public let low: UInt8

    /// Creates the halves.
    /// - Parameters:
    ///   - high: The four most significant bits.
    ///   - low: The four least significant bits.
    public init(high: UInt8, low: UInt8) {
        self.high = high
        self.low = low
    }
}

/// A timestamp as its wire fields: 16 + 32 bits of seconds, 32 bits of nanoseconds.
public struct TimestampFields: Sendable, Hashable {
    /// The seconds' 16 most significant bits.
    public let secondsHigh: UInt16
    /// The seconds' 32 least significant bits.
    public let secondsLow: UInt32
    /// The nanoseconds.
    public let nanoseconds: UInt32

    /// Creates the fields.
    /// - Parameters:
    ///   - secondsHigh: The seconds' 16 most significant bits.
    ///   - secondsLow: The seconds' 32 least significant bits.
    ///   - nanoseconds: The nanoseconds.
    public init(secondsHigh: UInt16, secondsLow: UInt32, nanoseconds: UInt32) {
        self.secondsHigh = secondsHigh
        self.secondsLow = secondsLow
        self.nanoseconds = nanoseconds
    }
}

/// A type-length-value extension after a message's body (IEEE 1588 §14).
public struct PTPTLV: Sendable, Hashable {
    /// The TLV type (`0x0003` organization extension, `0x0008` path trace, …).
    public let type: UInt16
    /// The value.
    public let value: [UInt8]

    /// Creates a TLV.
    /// - Parameters:
    ///   - type: The TLV type.
    ///   - value: The value; at most 65,535 bytes.
    public init(type: UInt16, value: [UInt8]) {
        self.type = type
        self.value = value
    }
}
