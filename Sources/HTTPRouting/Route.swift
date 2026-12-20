// SPDX-License-Identifier: Apache-2.0

import FP

/// Why a request doesn't match a route, or a value can't be printed as one.
public typealias RouteError = ParseError<Int>

/// One description of a request shape that both matches requests and builds them.
///
/// A `Route<A>` is FP's `Codec` over ``RouteToken``s: parsing a request gives an `A`, printing an
/// `A` gives the request back, from the same description (Rendel and Ostermann's invertible
/// syntax). Routes are built from the method, literal path segments, captured segments and query
/// items, and an enum of all an app's routes comes in through its `@Prisms`:
///
/// ```swift
/// @Prisms
/// enum API: Equatable, Sendable {
///     case users
///     case user(id: Int)
///     case search(term: String, page: Int?)
/// }
///
/// let page = Route<Int>.query("page").optional()
/// let api = Route<API>.oneOf(
///     Route.get.path("users").end.map(API.prism.users),
///     Route.get.path("users").capture(Route<Int>.segment).end.map(API.prism.user),
///     Route.get.path("search").capture(Route<String>.query("q")).and(page).end.map(API.prism.search)
/// )
///
/// api.match(RouteRequest(method: "GET", target: "/users/42"))     // .success(.user(id: 42))
/// api.request(for: .search(term: "a b", page: nil)).map(\.target)  // .success("/search?q=a%20b")
/// ```
public typealias Route<A: Sendable> = Codec<RouteInput, RouteError, A>

// MARK: - Method and literal path

public extension Biparser where Input == RouteInput, E == RouteError, U == Void, V == Void {
    /// Matches the HTTP method `name` (case-insensitive) and prints it.
    static func method(_ name: String) -> Route<Void> {
        literal([.method(name.uppercased())])
    }

    /// `GET`.
    static var get: Route<Void> { method("GET") }
    /// `POST`.
    static var post: Route<Void> { method("POST") }
    /// `PUT`.
    static var put: Route<Void> { method("PUT") }
    /// `PATCH`.
    static var patch: Route<Void> { method("PATCH") }
    /// `DELETE`.
    static var delete: Route<Void> { method("DELETE") }
    /// `HEAD`.
    static var head: Route<Void> { method("HEAD") }
    /// `OPTIONS`.
    static var options: Route<Void> { method("OPTIONS") }

    /// Matches the literal segments of `path` (`"users"`, or `"api/v1/users"`) and prints them.
    static func path(_ path: String) -> Route<Void> {
        literal(RouteInput(path.split(separator: "/", omittingEmptySubsequences: true).map { .segment(String($0)) }))
    }

    /// Matches where the path ends (query items may follow); prints nothing.
    static var endOfPath: Route<Void> {
        Route<Void>(
            parser: Parser { input in
                guard case .segment = input.first else { return .success(()) }
                return .failure(ParseError(at: input.startIndex, expected: ["end of path"]))
            },
            printer: Printer { _ in Printer<RouteInput, RouteError, Void, Void>.write(()) { _ in } }
        )
    }
}

// MARK: - Captured segments and query items

public extension Biparser where Input == RouteInput, E == RouteError, U == V, V: LosslessStringConvertible {
    /// The next path segment as a `V` (`Route<Int>.segment`, `Route<String>.segment`).
    static var segment: Route<V> {
        Route<V>(
            parser: Parser { input in
                guard case let .segment(text) = input.first, let value = V(text) else {
                    return .failure(ParseError(at: input.startIndex, expected: ["\(V.self) segment"]))
                }
                input.removeFirst()
                return .success(value)
            },
            printer: Printer { value in Printer<RouteInput, RouteError, V, V>.write(value) { $0.append(.segment(value.description)) } }
        )
    }

    /// The query item `name` as a `V`, wherever it is in the query. Use `.optional()` for an item
    /// that may be missing.
    static func query(_ name: String) -> Route<V> {
        Route<V>(
            parser: Parser { input in
                guard let index = input.firstIndex(where: { token in
                    if case .query(name, _) = token { true } else { false }
                }),
                    case let .query(_, text) = input[index],
                    let value = V(text)
                else { return .failure(ParseError(at: input.startIndex, expected: ["\(V.self) query item \(name)"])) }
                input.remove(at: index)
                return .success(value)
            },
            printer: Printer { value in
                Printer<RouteInput, RouteError, V, V>.write(value) { $0.append(.query(name: name, value: value.description)) }
            }
        )
    }
}

// MARK: - Building a route

public extension Biparser where Input == RouteInput, E == RouteError, U == V {
    /// This route, then the literal segments of `path`.
    func path(_ path: String) -> Route<V> {
        seqLeft(Route<Void>.path(path))
    }

    /// This route, then the end of the path: nothing else may follow but query items.
    var end: Route<V> {
        seqLeft(Route<Void>.endOfPath)
    }

    /// This route paired with `other`, matched after it.
    func and<B: Sendable>(_ other: Route<B>) -> Route<(V, B)> {
        zip(other)
    }

    /// This route as one case of an enum, through the case's prism. The route backtracks when it
    /// fails, so `oneOf` tries the next case; printing any other case fails, so `oneOf` prints with
    /// the matching one.
    func map<S: Sendable>(_ prism: Prism<S, V>) -> Route<S> {
        attempt().map(prism.partial(), expecting: "\(S.self)")
    }

    /// Matches a whole request; query items the route doesn't read are ignored.
    func match(_ request: RouteRequest) -> Result<V, RouteError> {
        let (result, rest) = parse(RouteInput(request.tokens))
        return result.flatMap { value in
            rest.contains(where: { if case .query = $0 { false } else { true } })
                ? .failure(ParseError(at: rest.startIndex, expected: ["end of request"]))
                : .success(value)
        }
    }

    /// The request for `value`, built by printing it.
    func request(for value: V) -> Result<RouteRequest, RouteError> {
        print(value).map(RouteRequest.init(tokens:))
    }
}

public extension Biparser where Input == RouteInput, E == RouteError, U == Void, V == Void {
    /// This route, then `other`'s value.
    func capture<B: Sendable>(_ other: Route<B>) -> Route<B> {
        seqRight(other)
    }
}

public extension Biparser where Input == RouteInput, E == RouteError {
    /// This pair, then a third value, flattened into a triple.
    func and<A: Sendable, B: Sendable, C: Sendable>(_ other: Route<C>) -> Route<(A, B, C)> where U == (A, B), V == (A, B) {
        zip(other).map(
            PartialIso<((A, B), C), (A, B, C), Never>(
                apply: { .success(($0.0.0, $0.0.1, $0.1)) },
                unapply: { .success((($0.0, $0.1), $0.2)) }
            ),
            expecting: "triple"
        )
    }
}
