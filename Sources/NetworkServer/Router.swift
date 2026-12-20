// SPDX-License-Identifier: Apache-2.0

#if canImport(NIOCore)
import Core
import Foundation
import FP
import HTTPRouting
import ReactiveConcurrency
import ReactiveConcurrencyTransformers

/// An ordered list of routes. A request goes to the first route that matches it and answers with
/// anything other than `404`; `<|>` concatenates the lists, ``empty`` is the empty list.
///
/// A route is an HTTPRouting `Route`, the same description that builds links to it, with what to
/// do for the value it matched:
///
/// ```swift
/// let router = Router<AppEnv>.route(api) { route, request in
///     switch route {
///     case .users: Reader { env in env.users.map(Response.json) }
///     case let .user(id): Reader { env in env.user(id).map(Response.json) }
///     }
/// }
/// ```
public struct Router<Env: Sendable>: Sendable {
    private let routes: [@Sendable (Request) -> RouteEffect<Env, Response>]

    /// Runs the router for one request: read `Env`, then publish the response.
    /// - Parameter request: The request to serve.
    /// - Returns: The response, or `404` when no route matches.
    public func handle(_ request: Request) -> Reader<Env, Publisher<Response, ResponseError>> {
        Reader { [routes] env in dispatch(routes, request, env) }
    }

    /// The empty router: always `404`. Identity for `<|>`.
    public static var empty: Router<Env> {
        Router(routes: [])
    }

    /// The same router, reading its environment from a larger one.
    /// - Parameter f: How to get this router's environment from `World`.
    /// - Returns: A router over `World`.
    public func contramap<World: Sendable>(_ f: @escaping @Sendable (World) -> Env) -> Router<World> {
        Router<World>(routes: routes.map { route in
            { request in route(request).mapReaderT { $0.contramap(f) } }
        })
    }
}

// MARK: - Routes

public extension Router {
    /// Serves the requests `route` matches, with an effect.
    /// - Parameters:
    ///   - route: Which requests, and the value each one means.
    ///   - handle: The response for a matched value and its request, reading the environment.
    /// - Returns: A router with this one route.
    static func route<R: Sendable>(
        _ route: Route<R>,
        handle: @escaping @Sendable (R, Request) -> Reader<Env, Publisher<Response, ResponseError>>
    ) -> Router<Env> {
        let serve: @Sendable (Request) -> RouteEffect<Env, Response> = { request in
            switch route.match(RouteRequest(method: request.method.rawValue, target: request.uri)) {
            case let .success(value): RouteEffect<Env, Response>(handle(value, request))
            case .failure: RouteEffect<Env, Response>(Reader { _ in Publisher.fail(.notFound) })
            }
        }
        return Router(routes: [serve])
    }

    /// Serves the requests `route` matches, with a pure response.
    /// - Parameters:
    ///   - route: Which requests, and the value each one means.
    ///   - respond: The response for a matched value and its request.
    /// - Returns: A router with this one route.
    static func route<R: Sendable>(
        _ route: Route<R>,
        respond: @escaping @Sendable (R, Request) -> Result<Response, ResponseError>
    ) -> Router<Env> {
        Router.route(route) { value, request in Reader { _ in Publisher.future { respond(value, request) } } }
    }
}

// One publisher tries the routes in order, so the cost of a request grows with the routes tried,
// not with how deeply `<|>` nested them. A route that finishes without a response ends the request
// with no response, as a `catch` chain would.
private func dispatch<Env: Sendable>(
    _ routes: [@Sendable (Request) -> RouteEffect<Env, Response>],
    _ request: Request,
    _ env: Env
) -> Publisher<Response, ResponseError> {
    Publisher { continuation async throws(ResponseError) in
        for route in routes {
            switch await route(request).rawValue(env).firstResultTask().run() {
            case let .success(response)?:
                continuation.yield(response)
                return
            case let .failure(error)? where error.status == .notFound:
                continue
            case let .failure(error)?:
                continuation.fail(error)
                return
            case nil:
                return
            }
        }
        continuation.fail(.notFound)
    }
}

struct SendableHandler: @unchecked Sendable {
    let call: @Sendable (Request) -> Publisher<Response, ResponseError>
    func callAsFunction(_ request: Request) -> Publisher<Response, ResponseError> { call(request) }
}

// MARK: - Alternative

public extension Router {
    /// Tries `lhs`'s routes, then `rhs`'s.
    static func alt(_ lhs: Router<Env>, _ rhs: @autoclosure () -> Router<Env>) -> Router<Env> {
        Router(routes: lhs.routes + rhs().routes)
    }
}

/// Tries `lhs`'s routes, then `rhs`'s.
public func <|> <Env: Sendable>(_ lhs: Router<Env>, _ rhs: @autoclosure () -> Router<Env>) -> Router<Env> {
    Router.alt(lhs, rhs())
}
#endif
