// SPDX-License-Identifier: Apache-2.0

import FP

// MARK: - Isos

public extension DNSRecordType {
    /// A record type is its 16-bit wire code.
    static let iso: Iso<DNSRecordType, UInt16> = CoreFP.iso(
        get: { $0.rawValue },
        reverseGet: DNSRecordType.init(rawValue:)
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

    /// The wire word is the flag bit plus the class. Lossless for every word, and for every
    /// field whose class fits in 15 bits (larger classes are masked).
    public static let iso: Iso<UInt16, DNSClassField> = CoreFP.iso(
        get: { DNSClassField(flag: $0 & 0x8000 != 0, recordClass: $0 & 0x7FFF) },
        reverseGet: { ($0.flag ? 0x8000 : 0) | ($0.recordClass & 0x7FFF) }
    )
}

// MARK: - Prisms (the `@Prisms([.prisms])` shape)

public extension DNSRecordData {
    struct Prisms: Sendable {
        public let a: CoreFP.Prism<DNSRecordData, [UInt8]> = CoreFP.prism(
            preview: { (data: DNSRecordData) in
                guard case let .a(bytes) = data else { return nil }
                return bytes
            },
            review: DNSRecordData.a
        )
        public let aaaa: CoreFP.Prism<DNSRecordData, [UInt8]> = CoreFP.prism(
            preview: { (data: DNSRecordData) in
                guard case let .aaaa(bytes) = data else { return nil }
                return bytes
            },
            review: DNSRecordData.aaaa
        )
        public let ptr: CoreFP.Prism<DNSRecordData, DNSName> = CoreFP.prism(
            preview: { (data: DNSRecordData) in
                guard case let .ptr(name) = data else { return nil }
                return name
            },
            review: DNSRecordData.ptr
        )
        public let srv: CoreFP.Prism<DNSRecordData, DNSServiceLocation> = CoreFP.prism(
            preview: { (data: DNSRecordData) in
                guard case let .srv(location) = data else { return nil }
                return location
            },
            review: DNSRecordData.srv
        )
        public let txt: CoreFP.Prism<DNSRecordData, [[UInt8]]> = CoreFP.prism(
            preview: { (data: DNSRecordData) in
                guard case let .txt(strings) = data else { return nil }
                return strings
            },
            review: DNSRecordData.txt
        )
        public let other: CoreFP.Prism<DNSRecordData, [UInt8]> = CoreFP.prism(
            preview: { (data: DNSRecordData) in
                guard case let .other(bytes) = data else { return nil }
                return bytes
            },
            review: DNSRecordData.other
        )
    }

    static var prism: Prisms { Prisms() }
}

// MARK: - Lenses (the `@Lenses` shape: reconstruction lenses for `let` properties)

public extension DNSResourceRecord {
    struct Lenses: Sendable {
        public let name: CoreFP.Lens<DNSResourceRecord, DNSName> = CoreFP.lens(\.name) { record, name in
            DNSResourceRecord(
                name: name,
                type: record.type,
                cacheFlush: record.cacheFlush,
                recordClass: record.recordClass,
                ttl: record.ttl,
                data: record.data
            )
        }

        public let ttl: CoreFP.Lens<DNSResourceRecord, UInt32> = CoreFP.lens(\.ttl) { record, ttl in
            DNSResourceRecord(
                name: record.name,
                type: record.type,
                cacheFlush: record.cacheFlush,
                recordClass: record.recordClass,
                ttl: ttl,
                data: record.data
            )
        }

        public let data: CoreFP.Lens<DNSResourceRecord, DNSRecordData> = CoreFP.lens(\.data) { record, data in
            DNSResourceRecord(
                name: record.name,
                type: record.type,
                cacheFlush: record.cacheFlush,
                recordClass: record.recordClass,
                ttl: record.ttl,
                data: data
            )
        }
    }

    static var lens: Lenses { Lenses() }
}
