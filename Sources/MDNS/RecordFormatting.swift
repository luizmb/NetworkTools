// SPDX-License-Identifier: Apache-2.0

import Foundation

public enum RecordFormatting {
    /// The DNS-SD key/value view of TXT strings (RFC 6763 §6).
    ///
    /// `key=value` gives `value`; a bare `key` gives `""`. Empty strings, strings starting with `=`,
    /// keys seen before (the first occurrence wins, case-insensitively) and values that are not
    /// UTF-8 are skipped.
    /// - Parameter strings: The TXT record's character strings.
    /// - Returns: The dictionary.
    public static func txtDictionary(_ strings: [[UInt8]]) -> [String: String] {
        strings
            .compactMap(keyValue)
            .reduce(into: (seen: Set<String>(), dictionary: [String: String]())) { acc, pair in
                guard acc.seen.insert(pair.key.lowercased()).inserted else { return }
                acc.dictionary[pair.key] = pair.value
            }
            .dictionary
    }

    private static func keyValue(_ bytes: [UInt8]) -> (key: String, value: String)? {
        let separator = bytes.firstIndex(of: UInt8(ascii: "="))
        let keyBytes = separator.map { bytes[..<$0] } ?? bytes[...]
        let valueBytes = separator.map { bytes[($0 + 1)...] } ?? []
        guard !keyBytes.isEmpty,
              let key = String(bytes: keyBytes, encoding: .utf8),
              let value = String(bytes: valueBytes, encoding: .utf8)
        else { return nil }
        return (key: key, value: value)
    }

    /// Dotted-decimal text of a 4-byte IPv4 address.
    /// - Parameter bytes: The address bytes.
    /// - Returns: The text, or `nil` when `bytes` is not 4 bytes long.
    public static func ipv4String(_ bytes: [UInt8]) -> String? {
        bytes.count == 4 ? bytes.map(String.init).joined(separator: ".") : nil
    }

    /// RFC 5952 text of a 16-byte IPv6 address: lowercase hex, no leading zeros, and the longest
    /// run of two or more zero groups (the first, on a tie) written as `::`.
    /// - Parameter bytes: The address bytes.
    /// - Returns: The text, or `nil` when `bytes` is not 16 bytes long.
    public static func ipv6String(_ bytes: [UInt8]) -> String? {
        guard bytes.count == 16 else { return nil }
        let groups = stride(from: 0, to: 16, by: 2).map { UInt16(bytes[$0]) << 8 | UInt16(bytes[$0 + 1]) }
        let hex = { (slice: ArraySlice<UInt16>) in slice.map { String($0, radix: 16) }.joined(separator: ":") }
        return longestZeroRun(groups).map { run in
            hex(groups[..<run.lowerBound]) + "::" + hex(groups[run.upperBound...])
        } ?? hex(groups[...])
    }

    private static func longestZeroRun(_ groups: [UInt16]) -> Range<Int>? {
        groups.indices
            .reduce(into: (best: Range<Int>?.none, start: Int?.none)) { acc, index in
                let start = groups[index] == 0 ? acc.start ?? index : nil
                acc.start = start
                if let start, index + 1 - start > acc.best.map(\.count) ?? 1 {
                    acc.best = start..<(index + 1)
                }
            }
            .best
    }

    /// Whether a 16-byte IPv6 address is link-local (`fe80::/10`), which is unusable without an
    /// interface scope.
    /// - Parameter bytes: The address bytes.
    /// - Returns: `true` for a link-local address.
    public static func isLinkLocalIPv6(_ bytes: [UInt8]) -> Bool {
        bytes.count == 16 && bytes[0] == 0xFE && bytes[1] & 0xC0 == 0x80
    }
}
