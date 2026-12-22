// SPDX-License-Identifier: Apache-2.0

// nil TXT (no record) is semantically distinct from [:] (empty record).
// swiftlint:disable discouraged_optional_collection
import FP
import FPMacros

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
    /// How often a running session checks its timers.
    public let tick: Duration

    public init(initialInterval: Duration, maximumInterval: Duration, tick: Duration = .milliseconds(250)) {
        self.initialInterval = initialInterval
        self.maximumInterval = maximumInterval
        self.tick = tick
    }

    /// 1 s, doubling up to one hour, as RFC 6762 §5.2 describes; timers checked every 250 ms.
    public static let standard = MDNSQuerierConfiguration(initialInterval: .seconds(1), maximumInterval: .seconds(3_600))
}

/// A cached record, when it arrived, and how many cache-maintenance queries were sent for it.
@Lenses(.lensesOnly)
public struct MDNSCacheEntry: Sendable, Hashable {
    public let record: DNSResourceRecord
    public let receivedAt: Duration
    /// How many of the refresh points (``MDNSQuerier/refreshPoints``) this copy has passed and
    /// been re-queried at. A fresh copy of the record starts again at `0`.
    public internal(set) var refreshes: Int

    public init(record: DNSResourceRecord, receivedAt: Duration, refreshes: Int = 0) {
        self.record = record
        self.receivedAt = receivedAt
        self.refreshes = refreshes
    }

    /// When the record's TTL runs out.
    public var expiresAt: Duration { receivedAt + .seconds(Int64(record.ttl)) }
}

/// The whole state of a querier. Time is a `Duration` on the session clock.
@Lenses(.lensesOnly)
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
    /// The earliest time anything is due: the next query, a record's refresh point or its expiry.
    /// A tick before it only moves the clock, so an idle querier costs almost nothing per tick.
    public internal(set) var wakeAt: Duration
}

/// An event a querier reacts to.
public enum MDNSQuerierInput: Sendable, Hashable {
    /// Time passed.
    case tick(at: Duration)
    /// A message arrived.
    case received(DNSMessage, at: Duration)
}

/// The outcome of resolving one instance.
@Prisms([.prisms])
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
            scheduledQuestions: [],
            wakeAt: start
        )
        return MDNSQuerierState.lens.scheduledQuestions.set(empty, questions(empty))
    }

    /// The points in a record's lifetime, in percent of its TTL, at which the querier asks for it
    /// again if no fresh copy arrived (RFC 6762 §5.2). Without them, a record whose only answer
    /// was lost would expire between two backed-off periodic queries and the service would
    /// disappear while it is still there. RFC 6762 adds up to 2% of random variation to each
    /// point; these are exact, so the querier stays deterministic.
    public static let refreshPoints = [80, 85, 90, 95]

    /// Reacts to one input: absorb it (advance the clock, purge, cache relevant records), restart
    /// the schedule if the questions changed, send the query if one is due, then ask again for
    /// the cached records that reached a refresh point. A tick before ``MDNSQuerierState/wakeAt``
    /// has nothing to do, so it only moves the clock and leaves the cache untouched.
    /// - Parameter configuration: The query timing.
    /// - Returns: For each input, the state transition, yielding the messages to multicast.
    public static func step(
        _ configuration: MDNSQuerierConfiguration
    ) -> @Sendable (MDNSQuerierInput) -> Stateful<MDNSQuerierState, [DNSMessage]> {
        { input in
            Stateful<MDNSQuerierState, MDNSQuerierState>.get >>- { state in
                switch input {
                case let .tick(now) where now < state.wakeAt:
                    MDNSQuerierState.lens.now.zoom(.put(now)) £> []
                case .tick,
                     .received:
                    work(input, configuration) <* scheduleWake
                }
            }
        }
    }

    /// The full reaction to an input.
    static func work(_ input: MDNSQuerierInput, _ configuration: MDNSQuerierConfiguration) -> Stateful<MDNSQuerierState, [DNSMessage]> {
        (absorb(input) *> reschedule(configuration) *> sendDueQuery(configuration)) >>- { sent in
            refreshDueRecords(alreadyAsked: sent.flatMap(\.questions)).map { sent + $0 }
        }
    }

    /// Records when the querier next has something to do.
    static let scheduleWake: Stateful<MDNSQuerierState, Void> = Stateful<MDNSQuerierState, MDNSQuerierState>.get >>- { state in
        MDNSQuerierState.lens.wakeAt.zoom(.put(wakeAt(state)))
    }

    /// The earliest of the next query, the next refresh point of each cached record, and each
    /// record's expiry.
    /// - Parameter state: The querier state.
    /// - Returns: When a tick next has work to do.
    public static func wakeAt(_ state: MDNSQuerierState) -> Duration {
        state.cache.reduce(state.nextQueryAt) { earliest, entry in
            min(earliest, nextRefresh(entry) ?? entry.expiresAt, entry.expiresAt)
        }
    }

    /// The entry's next refresh point not yet queried for, if any is left.
    static func nextRefresh(_ entry: MDNSCacheEntry) -> Duration? {
        refreshPoints.dropFirst(entry.refreshes).first.map { percent in
            entry.receivedAt + .seconds(Int64(entry.record.ttl)) * percent / 100
        }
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
