// SPDX-License-Identifier: Apache-2.0

extension MDNSQuerier {
    // MARK: - Cache

    static func purge(_ cache: [MDNSCacheEntry], at now: Duration) -> [MDNSCacheEntry] {
        cache.filter { $0.expiresAt > now }
    }

    /// Adds the records the query cares about: PTRs of the service type, SRV/TXT of its instances
    /// (only the resolved one, for a resolve), then A/AAAA of the SRV targets now in the cache.
    static func merge(
        _ records: [DNSResourceRecord],
        into cache: [MDNSCacheEntry],
        query: MDNSQuery,
        at now: Duration
    ) -> [MDNSCacheEntry] {
        let internet = records.filter { $0.recordClass == dnsClassInternet }
        let services = internet.filter { isServiceRecord($0, for: query) }.reduce(cache) { apply($1, to: $0, at: now) }
        let targets = Set(services.compactMap(Focus.srv.preview).map(\.target))
        return internet
            .filter { [.a, .aaaa].contains($0.type) && targets.contains($0.name) }
            .reduce(services) { apply($1, to: $0, at: now) }
    }

    private static func isServiceRecord(_ record: DNSResourceRecord, for query: MDNSQuery) -> Bool {
        switch (record.type, query) {
        case (.ptr, _): record.name == query.serviceType
        case (.srv, .browse),
             (.txt, .browse):
            record.name.parent == query.serviceType
        case let (.srv, .resolve(instance)),
             let (.txt, .resolve(instance)):
            record.name == instance
        default: false
        }
    }

    /// One record into the cache: a goodbye (TTL 0) removes it; a cache-flush record first drops
    /// same-name, same-type records older than one second (RFC 6762 §10.2); then the record
    /// replaces its previous copy.
    private static func apply(_ record: DNSResourceRecord, to cache: [MDNSCacheEntry], at now: Duration) -> [MDNSCacheEntry] {
        let sameRecord = { (entry: MDNSCacheEntry) in
            entry.record.name == record.name && entry.record.type == record.type && entry.record.data == record.data
        }
        let flushed = { (entry: MDNSCacheEntry) in
            record.cacheFlush
                && entry.record.name == record.name
                && entry.record.type == record.type
                && entry.receivedAt < now - .seconds(1)
        }
        let kept = cache.filter { !sameRecord($0) && !flushed($0) }
        return record.ttl == 0 ? kept : kept + [MDNSCacheEntry(record: record, receivedAt: now)]
    }

    // MARK: - Snapshots

    static func snapshot(_ name: DNSName, in cache: [MDNSCacheEntry]) -> MDNSServiceInstance {
        let location = records(.srv, named: name, in: cache).last.flatMap(Focus.srv.preview)
        let txt = records(.txt, named: name, in: cache).last.flatMap(Focus.txt.preview).map(RecordFormatting.txtDictionary)
        let host = location.map { location in cache.filter { $0.record.name == location.target } } ?? []
        let ipv4 = host.compactMap(Focus.a.preview).compactMap(RecordFormatting.ipv4String)
        let ipv6 = host
            .compactMap(Focus.aaaa.preview)
            .filter { !RecordFormatting.isLinkLocalIPv6($0) }
            .compactMap(RecordFormatting.ipv6String)
        return MDNSServiceInstance(
            name: name,
            host: location?.target,
            port: location?.port,
            txt: txt,
            addresses: unique(ipv4) + unique(ipv6)
        )
    }

    static func records(_ type: DNSRecordType, named name: DNSName, in cache: [MDNSCacheEntry]) -> [MDNSCacheEntry] {
        cache.filter { $0.record.type == type && $0.record.name == name }
    }

    static func unique<A: Hashable>(_ values: [A]) -> [A] {
        values.reduce(into: (seen: Set<A>(), kept: [A]())) { acc, value in
            if acc.seen.insert(value).inserted { acc.kept.append(value) }
        }
        .kept
    }
}
