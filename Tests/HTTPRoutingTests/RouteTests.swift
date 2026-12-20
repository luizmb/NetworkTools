// SPDX-License-Identifier: Apache-2.0

import FP
import FPMacros
import HTTPRouting
import Testing

@Prisms
enum API: Equatable, Sendable {
    case users
    case user(id: Int)
    case newUser
    case userPosts(id: Int, page: Int?)
    case search(term: String, page: Int?)
    case createUser
}

private let users = Route.get.path("users").end.map(API.prism.users)
private let newUser = Route.get.path("users/new").end.map(API.prism.newUser)
private let user = Route.get.path("users").capture(Route<Int>.segment).end.map(API.prism.user)
private let page = Route<Int>.query("page").optional()
private let userPosts = Route.get.path("users").capture(Route<Int>.segment).path("posts").and(page).end.map(API.prism.userPosts)
private let search = Route.get.path("search").capture(Route<String>.query("q")).and(page).end.map(API.prism.search)
private let createUser = Route.post.path("users").end.map(API.prism.createUser)

private let api = Route<API>.oneOf(users, user, newUser, userPosts, search, createUser)

private func get(_ target: String) -> Result<API, RouteError> {
    api.match(RouteRequest(method: "GET", target: target))
}

@Suite struct RouteMatchingTests {
    @Test func matchesLiteralPaths() {
        #expect(get("/users") == .success(.users))
        #expect(get("/users/") == .success(.users))
    }

    @Test func capturesTypedSegments() {
        #expect(get("/users/42") == .success(.user(id: 42)))
    }

    @Test func backtracksToTheNextCase() {
        // `user` reads "users" before failing on "new"; `oneOf` still tries `newUser`.
        #expect(get("/users/new") == .success(.newUser))
    }

    @Test func readsQueryItemsInAnyOrder() {
        #expect(get("/search?page=2&q=swift") == .success(.search(term: "swift", page: 2)))
        #expect(get("/search?q=swift") == .success(.search(term: "swift", page: nil)))
    }

    @Test func ignoresQueryItemsTheRouteDoesNotRead() {
        #expect(get("/users/42?utm_source=mail") == .success(.user(id: 42)))
    }

    @Test func decodesPercentEncoding() {
        #expect(get("/search?q=a%20b+c") == .success(.search(term: "a b c", page: nil)))
    }

    @Test func matchesTheMethod() {
        #expect(api.match(RouteRequest(method: "post", target: "/users")) == .success(.createUser))
        #expect((try? api.match(RouteRequest(method: "DELETE", target: "/users")).get()) == nil)
    }

    @Test func rejectsExtraSegmentsAndMissingItems() {
        #expect((try? get("/users/42/extra").get()) == nil)
        #expect((try? get("/search").get()) == nil)
        #expect((try? get("/users/abc").get()) == nil)
    }
}

@Suite struct RoutePrintingTests {
    @Test func printsEachCase() {
        #expect(api.request(for: .users).map(\.target) == .success("/users"))
        #expect(api.request(for: .user(id: 7)).map(\.target) == .success("/users/7"))
        #expect(api.request(for: .userPosts(id: 7, page: 3)).map(\.target) == .success("/users/7/posts?page=3"))
        #expect(api.request(for: .search(term: "a b/c", page: nil)).map(\.target) == .success("/search?q=a%20b/c"))
        #expect(api.request(for: .createUser).map(\.method) == .success("POST"))
    }

    @Test func roundTripsEveryCase() {
        let all: [API] = [
            .users, .user(id: 1), .newUser, .userPosts(id: 2, page: nil), .userPosts(id: 2, page: 9),
            .search(term: "x & y", page: 1), .createUser,
        ]
        for route in all {
            let request = api.request(for: route)
            #expect(request.flatMap { api.match(RouteRequest(method: $0.method, target: $0.target)) } == .success(route))
        }
    }
}
