// SPDX-License-Identifier: Apache-2.0

import FP

extension MDNSResponder {
    // MARK: Records

    /// Every record of the advertisement: the host's addresses, and per service its PTR, SRV and
    /// TXT plus the service-type enumeration PTR (RFC 6763 §9).
    public static func records(_ advertisement: MDNSAdvertisement, _ configuration: MDNSResponderConfiguration) -> [DNSResourceRecord] {
        let enumeration = DNSName("_services._dns-sd._udp").labels + advertisement.domain.labels
        let shared = advertisement.services.flatMap { service in
            [
                DNSResourceRecord(name: service.type, type: .ptr, ttl: configuration.otherTTL, data: .ptr(service.name)),
                DNSResourceRecord(name: DNSName(labels: enumeration), type: .ptr, ttl: configuration.otherTTL, data: .ptr(service.type)),
            ]
        }
        return uniqueRecords(advertisement, configuration) + unique(shared)
    }

    /// The records only this host may hold, sent with the cache-flush bit.
    static func uniqueRecords(_ advertisement: MDNSAdvertisement, _ configuration: MDNSResponderConfiguration) -> [DNSResourceRecord] {
        let host = advertisement.hostName
        let addresses = advertisement.addresses.compactMap { bytes -> DNSResourceRecord? in
            switch bytes.count {
            case 4: DNSResourceRecord(name: host, type: .a, cacheFlush: true, ttl: configuration.hostTTL, data: .a(bytes))
            case 16: DNSResourceRecord(name: host, type: .aaaa, cacheFlush: true, ttl: configuration.hostTTL, data: .aaaa(bytes))
            default: nil
            }
        }
        let services = advertisement.services.flatMap { service in
            [
                DNSResourceRecord(
                    name: service.name,
                    type: .srv,
                    cacheFlush: true,
                    ttl: configuration.hostTTL,
                    data: .srv(DNSServiceLocation(priority: 0, weight: 0, port: service.port, target: host))
                ),
                DNSResourceRecord(
                    name: service.name,
                    type: .txt,
                    cacheFlush: true,
                    ttl: configuration.otherTTL,
                    data: .txt(service.txt.isEmpty ? [[]] : service.txt.map { Array($0.utf8) })
                ),
            ]
        }
        return addresses + services
    }

    /// The names probed for: the host and each service instance.
    static func uniqueNames(_ advertisement: MDNSAdvertisement) -> [DNSName] {
        unique([advertisement.hostName] + advertisement.services.map(\.name))
    }

    static func probe(_ advertisement: MDNSAdvertisement, _ configuration: MDNSResponderConfiguration, unicast: Bool) -> DNSMessage {
        DNSMessage(
            flags: DNSMessage.queryFlags,
            questions: uniqueNames(advertisement).map { DNSQuestion(name: $0, type: .any, unicastResponse: unicast) },
            authorities: uniqueRecords(advertisement, configuration).map { DNSResourceRecord.lens.cacheFlush.set($0, false) }
        )
    }

    static func announcement(_ advertisement: MDNSAdvertisement, _ configuration: MDNSResponderConfiguration) -> DNSMessage {
        DNSMessage(flags: DNSMessage.responseFlags, answers: records(advertisement, configuration))
    }

    // MARK: Names

    /// The next name after a conflict: `Living Room` → `Living Room (2)` → `Living Room (3)`
    /// for an instance (RFC 6763 §4.1 style); `pi` → `pi-2` → `pi-3` for the host.
    static func rename(_ name: DNSName, in advertisement: MDNSAdvertisement) -> MDNSAdvertisement {
        if name == advertisement.hostName {
            return MDNSAdvertisement.lens.host.set(advertisement, numbered(advertisement.host, separator: "-", open: "", close: ""))
        }
        return MDNSAdvertisement.lens.services.set(advertisement, advertisement.services.map { service in
            service.name == name ? MDNSAdvertisedService.lens.instance.set(
                service,
                numbered(service.instance, separator: " (", open: "", close: ")")
            ) : service
        })
    }

    static func numbered(_ label: String, separator: String, open: String, close: String) -> String {
        let base = close.isEmpty ? label : String(label.dropLast(close.count))
        let parts = base.components(separatedBy: separator)
        if close.isEmpty || label.hasSuffix(close), parts.count > 1, let last = parts.last, let number = Int(last), number >= 2 {
            return parts.dropLast().joined(separator: separator) + separator + open + String(number + 1) + close
        }
        return label + separator + open + "2" + close
    }

    static func newName(for name: DNSName, from old: MDNSAdvertisement, to new: MDNSAdvertisement) -> DNSName {
        name == old.hostName ? new.hostName : zip(old.services, new.services).first { $0.0.name == name }.map(\.1.name) ?? name
    }

    // MARK: Comparing records

    /// The same record, ignoring TTL and the cache-flush bit.
    static func sameRecord(_ lhs: DNSResourceRecord, _ rhs: DNSResourceRecord) -> Bool {
        lhs.name == rhs.name && lhs.type == rhs.type && lhs.recordClass == rhs.recordClass && lhs.data == rhs.data
    }

    /// Whether `ours` sorts before `theirs` in the §8.2 order: class, then type, then rdata bytes,
    /// record by record after sorting each set; a set that runs out first sorts first.
    static func precedes(_ ours: [DNSResourceRecord], _ theirs: [DNSResourceRecord]) -> Bool {
        let key: (DNSResourceRecord) -> [UInt8] = { record in
            bigEndian(record.recordClass) + bigEndian(record.type.rawValue) + rdata(record.data)
        }
        let mine = ours.map(key).sorted { $0.lexicographicallyPrecedes($1) }
        let others = theirs.map(key).sorted { $0.lexicographicallyPrecedes($1) }
        return mine.lexicographicallyPrecedes(others) { $0.lexicographicallyPrecedes($1) }
    }

    /// A record's data on the wire; data that can't be encoded never reaches the network, so it sorts as empty.
    static func rdata(_ data: DNSRecordData) -> [UInt8] {
        switch DNSWriter.recordData.run(data) {
        case let .success(bytes): bytes
        case .failure: []
        }
    }

    static func bigEndian(_ value: UInt16) -> [UInt8] {
        [UInt8(value >> 8), UInt8(value & 0xFF)]
    }

    static func unique<A: Hashable>(_ values: [A]) -> [A] {
        values.reduce(into: (seen: Set<A>(), kept: [A]())) { acc, value in
            if acc.seen.insert(value).inserted { acc.kept.append(value) }
        }.kept
    }
}
