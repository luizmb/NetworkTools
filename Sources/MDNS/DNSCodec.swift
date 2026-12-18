// SPDX-License-Identifier: Apache-2.0

import Core
import FP

/// The DNS wire format (RFC 1035 §4), kept apart from the message model: the message is data, and
/// these `Convert` values and `Iso`s are the one place that knows its bytes.
public enum DNSCodec {
    /// Decodes a DNS message. Bytes after the last record are ignored; record data of a known type
    /// that does not parse is kept as ``DNSRecordData/other(_:)`` rather than failing the message.
    public static let decoder = Convert<[UInt8], DNSMessage, DNSDecodingError> { bytes in
        DNSWire.message(bytes).parse(bytes[...]).map(\.value)
    }

    /// Encodes a DNS message, names uncompressed (``DNSWriter/message``).
    public static let encoder: DNSEncoder<DNSMessage> = DNSWriter.message

    /// A record type ↔ its 16-bit wire code.
    public static let recordType: Iso<DNSRecordType, UInt16> = CoreFP.iso(
        get: \.rawValue,
        reverseGet: DNSRecordType.init(rawValue:)
    )

    /// The 16-bit class word ↔ mDNS's top flag bit and the 15-bit class. Lossless for every word,
    /// and for every field whose class fits in 15 bits (larger classes are masked).
    public static let classField: Iso<UInt16, DNSClassField> = CoreFP.iso(
        get: { DNSClassField(flag: $0 & 0x8000 != 0, recordClass: $0 & 0x7FFF) },
        reverseGet: { ($0.flag ? 0x8000 : 0) | ($0.recordClass & 0x7FFF) }
    )
}

/// The 16-bit class word of a question or record, split into mDNS's top flag bit ("QU" in a
/// question, "cache-flush" in a record, RFC 6762 §18.12–13) and the 15-bit class.
public struct DNSClassField: Sendable, Hashable {
    /// Bit 15.
    public let flag: Bool
    /// Bits 0–14 (`IN` = 1).
    public let recordClass: UInt16

    public init(flag: Bool, recordClass: UInt16) {
        self.flag = flag
        self.recordClass = recordClass
    }
}
