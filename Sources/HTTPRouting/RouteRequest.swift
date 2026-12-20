// SPDX-License-Identifier: Apache-2.0

import Foundation

/// One piece of a request a route reads or writes: the method, a path segment, or a query item.
public enum RouteToken: Sendable, Hashable {
    /// The HTTP method, upper-case (`GET`, `POST`, …).
    case method(String)
    /// One path segment, percent-decoded.
    case segment(String)
    /// One query item, percent-decoded.
    case query(name: String, value: String)
}

/// What a ``Route`` reads when parsing and writes when printing.
public typealias RouteInput = ArraySlice<RouteToken>

/// The method, path and query of a request, independent of any server or client.
public struct RouteRequest: Sendable, Hashable {
    /// The HTTP method, upper-case.
    public let method: String
    /// The path segments, percent-decoded, without empty segments.
    public let path: [String]
    /// The query items, percent-decoded, in order.
    public let query: [QueryItem]

    /// One `name=value` pair of a query string.
    public struct QueryItem: Sendable, Hashable {
        /// The item's name.
        public let name: String
        /// The item's value; empty for a bare `name`.
        public let value: String

        /// Creates a query item.
        public init(name: String, value: String) {
            self.name = name
            self.value = value
        }
    }

    /// Creates a request from its parts.
    public init(method: String, path: [String], query: [QueryItem] = []) {
        self.method = method.uppercased()
        self.path = path
        self.query = query
    }

    /// Creates a request from a method and a request target such as `/users/42?page=2`.
    /// Segments and query items are percent-decoded; `+` in the query reads as a space.
    public init(method: String, target: String) {
        let parts = target.split(separator: "?", maxSplits: 1, omittingEmptySubsequences: false)
        let path = parts.first.map(String.init) ?? ""
        let queryString = parts.count > 1 ? String(parts[1]) : ""
        self.init(
            method: method,
            path: path.split(separator: "/", omittingEmptySubsequences: true).map { Self.decode(String($0)) },
            query: queryString.split(separator: "&", omittingEmptySubsequences: true).map { pair in
                let item = pair.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
                return QueryItem(
                    name: Self.decode(String(item[0]).replacingOccurrences(of: "+", with: " ")),
                    value: item.count > 1 ? Self.decode(String(item[1]).replacingOccurrences(of: "+", with: " ")) : ""
                )
            }
        )
    }

    /// The request target, percent-encoded: `/users/42?page=2`.
    public var target: String {
        let pathPart = "/" + path.map { Self.encode($0, allowed: .segment) }.joined(separator: "/")
        guard !query.isEmpty else { return pathPart }
        return pathPart + "?" + query.map { Self.encode($0.name, allowed: .query) + "=" + Self.encode($0.value, allowed: .query) }
            .joined(separator: "&")
    }

    /// The request as the tokens a ``Route`` reads: the method, then the segments, then the query.
    public var tokens: [RouteToken] {
        [.method(method)] + path.map(RouteToken.segment) + query.map { .query(name: $0.name, value: $0.value) }
    }

    /// Collects printed tokens into a request; a missing method reads as `GET`.
    public init(tokens: some Sequence<RouteToken>) {
        var method = "GET"
        var path: [String] = []
        var query: [QueryItem] = []
        for token in tokens {
            switch token {
            case let .method(name): method = name
            case let .segment(segment): path.append(segment)
            case let .query(name, value): query.append(QueryItem(name: name, value: value))
            }
        }
        self.init(method: method, path: path, query: query)
    }

    private static func decode(_ text: String) -> String {
        text.removingPercentEncoding ?? text
    }

    private static func encode(_ text: String, allowed: CharacterSet) -> String {
        text.addingPercentEncoding(withAllowedCharacters: allowed) ?? text
    }
}

private extension CharacterSet {
    // RFC 3986 unreserved characters plus the sub-delimiters that are safe in each part.
    static let unreserved = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
    static let segment = unreserved.union(CharacterSet(charactersIn: "!$'()*,;:@"))
    static let query = unreserved.union(CharacterSet(charactersIn: "!$'()*,;:@/?"))
}
