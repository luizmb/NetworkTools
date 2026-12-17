// SPDX-License-Identifier: Apache-2.0

// nil TXT (no record) is semantically distinct from [:] (empty record).
// swiftlint:disable discouraged_optional_collection
import FP

/// What an mDNS querier looks for.
public enum MDNSQuery: Sendable, Hashable {
    /// Every instance of a service type, e.g. `_airplay._tcp.local`.
    case browse(serviceType: DNSName)
    /// One instance's host, port, addresses and TXT record, e.g. `Kitchen._airplay._tcp.local`.
    case resolve(instance: DNSName)

    /// The service type the query is about (`_airplay._tcp.local`).
    public var serviceType: DNSName {
        switch self {
        case let .browse(serviceType): serviceType
        case let .resolve(instance): instance.parent
        }
    }
}

/// What is known about one service instance at a point in time.
public struct MDNSServiceInstance: Sendable, Hashable {
    /// The full instance name, e.g. `Kitchen._airplay._tcp.local`.
    public let name: DNSName
    /// The SRV target host, once known.
    public let host: DNSName?
    /// The SRV port, once known.
    public let port: UInt16?
    /// The TXT record as key/value pairs, or `nil` while no TXT record is known.
    public let txt: [String: String]?
    /// The host's addresses: IPv4 first, then IPv6 (link-local IPv6 addresses are left out: they
    /// need an interface scope to be usable).
    public let addresses: [String]

    public init(name: DNSName, host: DNSName?, port: UInt16?, txt: [String: String]?, addresses: [String]) {
        self.name = name
        self.host = host
        self.port = port
        self.txt = txt
        self.addresses = addresses
    }

    /// The instance label, e.g. `"Kitchen"`.
    public var instanceName: String { name.labels.first ?? "" }
}

/// Timing of a querier's repeated questions.
public struct MDNSQuerierConfiguration: Sendable, Hashable {
    /// The delay between the first and the second query; it doubles after every query.
    public let initialInterval: Duration
    /// The longest delay between queries (RFC 6762 §5.2 asks for one hour).
    public let maximumInterval: Duration

    public init(initialInterval: Duration, maximumInterval: Duration) {
        self.initialInterval = initialInterval
        self.maximumInterval = maximumInterval
    }

    /// 1 s, doubling up to one hour, as RFC 6762 §5.2 describes.
    public static let standard = MDNSQuerierConfiguration(initialInterval: .seconds(1), maximumInterval: .seconds(3_600))
}

/// A cached record and when it arrived.
public struct MDNSCacheEntry: Sendable, Hashable {
    public let record: DNSResourceRecord
    public let receivedAt: Duration

    public init(record: DNSResourceRecord, receivedAt: Duration) {
        self.record = record
        self.receivedAt = receivedAt
    }

    /// When the record's TTL runs out.
    public var expiresAt: Duration { receivedAt + .seconds(Int64(record.ttl)) }
}

/// The whole state of a querier. Time is a `Duration` on the session clock.
public struct MDNSQuerierState: Sendable, Hashable {
    public let query: MDNSQuery
    /// When the session started; resolve timeouts count from here.
    public let startedAt: Duration
    /// The relevant records received and not yet expired.
    public internal(set) var cache: [MDNSCacheEntry]
    /// The time of the latest input.
    public internal(set) var now: Duration
    /// When the next query is due.
    public internal(set) var nextQueryAt: Duration
    /// The delay after the next query.
    public internal(set) var interval: Duration
    /// The questions the latest query schedule was made for; a change restarts the schedule.
    public internal(set) var scheduledQuestions: [DNSQuestion]
}

/// An event a querier reacts to.
public enum MDNSQuerierInput: Sendable, Hashable {
    /// Time passed.
    case tick(at: Duration)
    /// A message arrived.
    case received(DNSMessage, at: Duration)
}

/// The outcome of resolving one instance.
public enum MDNSResolution: Sendable, Hashable {
    /// Still waiting for the SRV, TXT or address records.
    case pending
    /// Port and at least one address are known (and the TXT record, unless the time ran out first).
    case resolved(MDNSServiceInstance)
    /// The time ran out before a port and an address were known.
    case timedOut
}

/// The mDNS querier as pure functions: a `Stateful` machine over ``MDNSQuerierInput``s that keeps
/// a record cache and says which queries to send. Sockets and clocks live elsewhere.
public enum MDNSQuerier {
    /// The state before anything happened: the first query is due at once.
    /// - Parameters:
    ///   - query: What to look for.
    ///   - configuration: The query timing.
    ///   - start: The session clock when the session starts.
    /// - Returns: The initial state.
    public static func initial(_ query: MDNSQuery, configuration: MDNSQuerierConfiguration, at start: Duration) -> MDNSQuerierState {
        let empty = MDNSQuerierState(
            query: query,
            startedAt: start,
            cache: [],
            now: start,
            nextQueryAt: start,
            interval: configuration.initialInterval,
            scheduledQuestions: []
        )
        return MDNSQuerierState.lens.scheduledQuestions.set(empty, questions(empty))
    }

    /// Reacts to one input: absorb it (advance the clock, purge, cache relevant records), restart
    /// the schedule if the questions changed, then send the query if one is due.
    /// - Parameter configuration: The query timing.
    /// - Returns: For each input, the state transition, yielding the messages to multicast.
    public static func step(
        _ configuration: MDNSQuerierConfiguration
    ) -> @Sendable (MDNSQuerierInput) -> Stateful<MDNSQuerierState, [DNSMessage]> {
        { input in absorb(input) *> reschedule(configuration) *> sendDueQuery(configuration) }
    }

    /// The instances currently known.
    /// - Parameter state: The querier state.
    /// - Returns: For a browse, every instance with a live PTR record, in order of discovery; for a
    ///   resolve, the instance once its SRV or TXT record is known.
    public static func services(_ state: MDNSQuerierState) -> [MDNSServiceInstance] {
        let names: [DNSName] = switch state.query {
        case let .browse(serviceType):
            records(.ptr, named: serviceType, in: state.cache)
                .compactMap(Focus.ptr.preview)
                .filter { $0.parent == serviceType }
        case let .resolve(instance):
            state.cache.contains { [.srv, .txt].contains($0.record.type) && $0.record.name == instance } ? [instance] : []
        }
        return unique(names).map { snapshot($0, in: state.cache) }
    }

    /// Whether a resolve has its answer.
    /// - Parameters:
    ///   - state: The state of a ``MDNSQuery/resolve(instance:)`` querier.
    ///   - timeout: How long to wait for the full answer, from the session's start.
    /// - Returns: The resolution so far.
    public static func resolution(_ state: MDNSQuerierState, timeout: Duration) -> MDNSResolution {
        switch (services(state).first { $0.port != nil && !$0.addresses.isEmpty }, state.now >= state.startedAt + timeout) {
        case let (.some(instance), _) where instance.txt != nil: .resolved(instance)
        case let (.some(instance), true): .resolved(instance)
        case (.none, true): .timedOut
        default: .pending
        }
    }

    /// The questions still worth asking.
    /// - Parameter state: The querier state.
    /// - Returns: PTR for a browse; for a resolve, SRV/TXT while unknown, then A/AAAA for the
    ///   target while it has no address.
    public static func questions(_ state: MDNSQuerierState) -> [DNSQuestion] {
        switch state.query {
        case let .browse(serviceType):
            return [DNSQuestion(name: serviceType, type: .ptr)]
        case let .resolve(instance):
            let known = Set(state.cache.filter { $0.record.name == instance }.map(\.record.type))
            let missing = [DNSRecordType.srv, .txt].filter { !known.contains($0) }.map { DNSQuestion(name: instance, type: $0) }
            let addressQuestions = snapshot(instance, in: state.cache).host
                .filter { host in !state.cache.contains { $0.record.name == host && [.a, .aaaa].contains($0.record.type) } }
                .map { host in [DNSQuestion(name: host, type: .a), DNSQuestion(name: host, type: .aaaa)] } ?? []
            return missing + addressQuestions
        }
    }

    /// Cached answers to include in a query so responders need not repeat them: records with more
    /// than half their TTL left (RFC 6762 §7.1), with their remaining TTL and no cache-flush bit.
    /// - Parameter state: The querier state.
    /// - Returns: The known answers.
    public static func knownAnswers(_ state: MDNSQuerierState) -> [DNSResourceRecord] {
        let asked = questions(state)
        return state.cache
            .filter { entry in asked.contains { $0.name == entry.record.name && $0.type == entry.record.type } }
            .filter { ($0.expiresAt - state.now) * 2 > .seconds(Int64($0.record.ttl)) }
            .map { entry in
                DNSResourceRecord(
                    name: entry.record.name,
                    type: entry.record.type,
                    ttl: UInt32(max(0, (entry.expiresAt - state.now).components.seconds)),
                    data: entry.record.data
                )
            }
    }
}

// MARK: - Optics

extension MDNSQuerierState {
    /// The `@Lenses` shape: key-path lenses for the `var` properties.
    struct Lenses: Sendable {
        let cache: CoreFP.Lens<MDNSQuerierState, [MDNSCacheEntry]> = CoreFP.lens(\.cache)
        let now: CoreFP.Lens<MDNSQuerierState, Duration> = CoreFP.lens(\.now)
        let nextQueryAt: CoreFP.Lens<MDNSQuerierState, Duration> = CoreFP.lens(\.nextQueryAt)
        let interval: CoreFP.Lens<MDNSQuerierState, Duration> = CoreFP.lens(\.interval)
        let scheduledQuestions: CoreFP.Lens<MDNSQuerierState, [DNSQuestion]> = CoreFP.lens(\.scheduledQuestions)
    }

    static var lens: Lenses { Lenses() }
}

public extension MDNSCacheEntry {
    /// The `@Lenses` shape: reconstruction lenses for the `let` properties.
    struct Lenses: Sendable {
        public let record: CoreFP.Lens<MDNSCacheEntry, DNSResourceRecord> = CoreFP.lens(\.record) { entry, record in
            MDNSCacheEntry(record: record, receivedAt: entry.receivedAt)
        }

        public let receivedAt: CoreFP.Lens<MDNSCacheEntry, Duration> = CoreFP.lens(\.receivedAt) { entry, receivedAt in
            MDNSCacheEntry(record: entry.record, receivedAt: receivedAt)
        }
    }

    static var lens: Lenses { Lenses() }
}

public extension MDNSResolution {
    /// The `@Prisms([.prisms])` shape.
    struct Prisms: Sendable {
        public let resolved: CoreFP.Prism<MDNSResolution, MDNSServiceInstance> = CoreFP.prism(
            preview: { (resolution: MDNSResolution) in
                guard case let .resolved(instance) = resolution else { return nil }
                return instance
            },
            review: MDNSResolution.resolved
        )
    }

    static var prism: Prisms { Prisms() }
}

/// Affine traversals from a cache entry into its record data, one per record type.
enum Focus {
    /// The record data of a cached entry.
    static let data: Lens<MDNSCacheEntry, DNSRecordData> = MDNSCacheEntry.lens.record >>> DNSResourceRecord.lens.data

    static let ptr: AffineTraversal<MDNSCacheEntry, DNSName> = data >>> DNSRecordData.prism.ptr
    static let srv: AffineTraversal<MDNSCacheEntry, DNSServiceLocation> = data >>> DNSRecordData.prism.srv
    static let txt: AffineTraversal<MDNSCacheEntry, [[UInt8]]> = data >>> DNSRecordData.prism.txt
    static let a: AffineTraversal<MDNSCacheEntry, [UInt8]> = data >>> DNSRecordData.prism.a
    static let aaaa: AffineTraversal<MDNSCacheEntry, [UInt8]> = data >>> DNSRecordData.prism.aaaa
}

// swiftlint:enable discouraged_optional_collection
