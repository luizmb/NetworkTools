# ``HTTPRouting``

One description of each request shape, used both to match requests and to build them.

## Overview

A ``Route`` is FP's `Codec` over the tokens of a request: its method, path segments and query
items. Parsing a request gives a value; printing the value gives the request back. Because both
directions come from the same description, a server's routes and the links that point at them
can't drift apart. The idea is Rendel and Ostermann's invertible syntax descriptions (*Unifying
Parsing and Pretty Printing*, Haskell Symposium 2010).

An app describes all its routes as one enum, and each case's route comes in through the case's
prism, which `@Prisms` generates:

```swift
@Prisms
enum API: Equatable, Sendable {
    case users
    case user(id: Int)
    case search(term: String, page: Int?)
}

let page = Route<Int>.query("page").optional()
let api = Route<API>.oneOf(
    Route.get.path("users").end.map(API.prism.users),
    Route.get.path("users").capture(Route<Int>.segment).end.map(API.prism.user),
    Route.get.path("search").capture(Route<String>.query("q")).and(page).end.map(API.prism.search)
)

api.match(RouteRequest(method: "GET", target: "/users/42"))     // .success(.user(id: 42))
api.request(for: .search(term: "a b", page: 2)).map(\.target)   // .success("/search?q=a%20b&page=2")
```

How routes read:
- **Method and literal path:** `Route.get`, `Route.post`, … and `.path("api/v1/users")`.
- **Captures:** `Route<Int>.segment` reads the next segment as any `LosslessStringConvertible`;
  `Route<Int>.query("page")` reads a query item wherever it is. `.optional()` makes either
  optional.
- **Pairing:** `capture(_:)` keeps only the new value, `and(_:)` pairs it with what came before
  (two or three values, matching the case's associated values).
- **End:** `.end` says the path ends there. Query items the route doesn't read are ignored.
- **Cases:** `.map(prism)` turns a route into one case of the enum. It backtracks when it fails,
  so `oneOf` tries the next case; printing another case fails, so `oneOf` prints with the right
  one.

``RouteRequest`` holds the method, the percent-decoded path segments and query items, and
converts to and from a request target string. The module has no server or client dependency:
NetworkServer's `Router` serves routes, and any client can build requests from them.

## Topics

### Routes
- ``Route``
- ``RouteError``

### Requests
- ``RouteRequest``
- ``RouteToken``
- ``RouteInput``
