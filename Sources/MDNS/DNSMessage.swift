// SPDX-License-Identifier: Apache-2.0

import FPMacros

/// A domain name as a list of labels, e.g. `["Kitchen", "_airplay", "_tcp", "local"]`.
///
/// Labels are kept as written (DNS-SD instance labels may contain spaces, dots and any UTF-8),
/// but equality and hashing ignore case, as DNS requires.
public struct DNSName: Sendable, Hashable, CustomStringConvertible {
    /// The labels, most specific first. The root is the empty list.
    public let labels: [String]

    /// Creates a name from its labels.
    /// - Parameter labels: The labels, most specific first.
    public init(labels: [String]) {
        self.labels = labels
    }

    /// Parses a dotted name such as `"_airplay._tcp.local."`. Empty labels are dropped, so this
    /// cannot express a label that contains a dot: use ``init(labels:)`` for instance names.
    /// - Parameter dotted: The dotted name.
    public init(_ dotted: String) {
        self.init(labels: dotted.split(separator: ".", omittingEmptySubsequences: true).map(String.init))
    }

    /// The name without its first label (`Kitchen._airplay._tcp.local` → `_airplay._tcp.local`).
    public var parent: DNSName { DNSName(labels: Array(labels.dropFirst())) }

    /// The name with `label` in front.
    /// - Parameter label: The new most specific label.
    /// - Returns: `label.self`.
    public func prepending(_ label: String) -> DNSName { DNSName(labels: [label] + labels) }

    /// Whether this name ends with `suffix` (case-insensitively).
    /// - Parameter suffix: The candidate ancestor.
    /// - Returns: `true` when the last labels equal `suffix`'s.
    public func hasSuffix(_ suffix: DNSName) -> Bool {
        labels.count >= suffix.labels.count && DNSName(labels: Array(labels.suffix(suffix.labels.count))) == suffix
    }

    /// The dotted form with a trailing dot (`"_airplay._tcp.local."`).
    public var description: String { labels.map { $0 + "." }.joined() }

    private var canonical: [String] { labels.map { $0.lowercased() } }

    public static func == (lhs: DNSName, rhs: DNSName) -> Bool { lhs.canonical == rhs.canonical }

    public func hash(into hasher: inout Hasher) { hasher.combine(canonical) }
}

/// A resource record type code (`TYPE`, RFC 1035 §3.2.2), open to values this library does not model.
public struct DNSRecordType: RawRepresentable, Sendable, Hashable, CustomStringConvertible {
    public let rawValue: UInt16

    public init(rawValue: UInt16) {
        self.rawValue = rawValue
    }

    /// IPv4 address.
    public static let a = DNSRecordType(rawValue: 1)
    /// Domain name pointer (DNS-SD browse answers).
    public static let ptr = DNSRecordType(rawValue: 12)
    /// Text strings (DNS-SD key/value metadata).
    public static let txt = DNSRecordType(rawValue: 16)
    /// IPv6 address.
    public static let aaaa = DNSRecordType(rawValue: 28)
    /// Service location: target host and port.
    public static let srv = DNSRecordType(rawValue: 33)
    /// Next secure record (mDNS uses it to assert which types a name does not have).
    public static let nsec = DNSRecordType(rawValue: 47)
    /// Any type (queries only).
    public static let any = DNSRecordType(rawValue: 255)

    public var description: String {
        switch self {
        case .a: "A"
        case .ptr: "PTR"
        case .txt: "TXT"
        case .aaaa: "AAAA"
        case .srv: "SRV"
        case .nsec: "NSEC"
        case .any: "ANY"
        default: "TYPE\(rawValue)"
        }
    }
}

/// The `IN` (Internet) record class, the only one mDNS uses.
public let dnsClassInternet: UInt16 = 1

/// The service location carried by an SRV record (RFC 2782).
public struct DNSServiceLocation: Sendable, Hashable {
    public let priority: UInt16
    public let weight: UInt16
    public let port: UInt16
    /// The host that offers the service; resolve it with A/AAAA queries.
    public let target: DNSName

    public init(priority: UInt16, weight: UInt16, port: UInt16, target: DNSName) {
        self.priority = priority
        self.weight = weight
        self.port = port
        self.target = target
    }
}

/// The decoded data of a resource record.
@Prisms([.prisms])
public enum DNSRecordData: Sendable, Hashable {
    /// An IPv4 address: 4 bytes.
    case a([UInt8])
    /// An IPv6 address: 16 bytes.
    case aaaa([UInt8])
    /// A name pointer.
    case ptr(DNSName)
    /// A service location.
    case srv(DNSServiceLocation)
    /// Character strings, each at most 255 bytes.
    case txt([[UInt8]])
    /// Any other data, or modelled data that did not parse, kept as raw bytes.
    case other([UInt8])
}

/// An entry of the question section.
public struct DNSQuestion: Sendable, Hashable {
    public let name: DNSName
    public let type: DNSRecordType
    /// mDNS "QU" bit: ask for a unicast reply (RFC 6762 §5.4).
    public let unicastResponse: Bool
    public let recordClass: UInt16

    public init(name: DNSName, type: DNSRecordType, unicastResponse: Bool = false, recordClass: UInt16 = dnsClassInternet) {
        self.name = name
        self.type = type
        self.unicastResponse = unicastResponse
        self.recordClass = recordClass
    }
}

/// A resource record of the answer, authority or additional section.
@Lenses(.lensesOnly)
public struct DNSResourceRecord: Sendable, Hashable {
    public let name: DNSName
    public let type: DNSRecordType
    /// mDNS "cache-flush" bit: this record replaces every older one with the same name, type and
    /// class (RFC 6762 §10.2).
    public let cacheFlush: Bool
    public let recordClass: UInt16
    /// Seconds the record may be cached. `0` announces that the record is gone ("goodbye").
    public let ttl: UInt32
    public let data: DNSRecordData

    public init(
        name: DNSName,
        type: DNSRecordType,
        cacheFlush: Bool = false,
        recordClass: UInt16 = dnsClassInternet,
        ttl: UInt32,
        data: DNSRecordData
    ) {
        self.name = name
        self.type = type
        self.cacheFlush = cacheFlush
        self.recordClass = recordClass
        self.ttl = ttl
        self.data = data
    }
}

/// A DNS message (RFC 1035 §4), as mDNS uses it.
public struct DNSMessage: Sendable, Hashable {
    /// The query identifier. mDNS multicast messages use `0`.
    public let id: UInt16
    /// The header flags word (QR, opcode, AA, TC, RD, RA, Z, AD, CD, RCODE).
    public let flags: UInt16
    public let questions: [DNSQuestion]
    public let answers: [DNSResourceRecord]
    public let authorities: [DNSResourceRecord]
    public let additionals: [DNSResourceRecord]

    public init(
        id: UInt16 = 0,
        flags: UInt16,
        questions: [DNSQuestion] = [],
        answers: [DNSResourceRecord] = [],
        authorities: [DNSResourceRecord] = [],
        additionals: [DNSResourceRecord] = []
    ) {
        self.id = id
        self.flags = flags
        self.questions = questions
        self.answers = answers
        self.authorities = authorities
        self.additionals = additionals
    }

    /// The QR bit: `true` for a response, `false` for a query.
    public var isResponse: Bool { flags & 0x8000 != 0 }

    /// Flags of an mDNS query (all zero).
    public static let queryFlags: UInt16 = 0x0000
    /// Flags of an mDNS response: QR and AA set.
    public static let responseFlags: UInt16 = 0x8400

    /// An mDNS query: the questions, plus answers the asker already knows (known-answer
    /// suppression, RFC 6762 §7.1).
    /// - Parameters:
    ///   - questions: What to ask.
    ///   - knownAnswers: Records already cached, which responders need not repeat.
    /// - Returns: The query message.
    public static func query(_ questions: [DNSQuestion], knownAnswers: [DNSResourceRecord] = []) -> DNSMessage {
        DNSMessage(flags: queryFlags, questions: questions, answers: knownAnswers)
    }
}
