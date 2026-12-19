// SPDX-License-Identifier: Apache-2.0

// NetworkServer is built on swift-nio (NIOPosix), which does not support Windows.
#if canImport(NIOHTTP1)
// swiftlint:disable file_length
import Core
import Foundation
import FP
import NIOHTTP1
import ReactiveConcurrency
import ReactiveConcurrencyOperators
import ReactiveConcurrencyTransformers
import Testing
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
@testable import NetworkServer

private typealias Empty = NetworkServer.Empty

// MARK: - Helpers

// Test bridges mirroring the old ZIO ergonomics on the new `Reader<Env, Publisher>` pipeline:
// `.provide(env)` narrows the reader to a `Publisher`, `.run()` awaits its single result.
private extension Reader {
    func provide(_ env: Environment) -> Output { self(env) }
}

private extension Publisher where Output == Response, Failure == ResponseError {
    func run() async -> Result<Response, ResponseError> {
        await firstResultTask().run() ?? .failure(.serverError("no response"))
    }
}

private extension Result {
    var isSuccess: Bool { if case .success = self { true } else { false } }
    var isFailure: Bool { !isSuccess }
}

private extension Result where Success == Response, Failure == ResponseError {
    var response: Response {
        switch self {
        case let .success(r): r
        case let .failure(e): Response(e)
        }
    }
}

private func jsonEncoder(_ configure: (JSONEncoder) -> Void = { _ in }) -> JSONEncoder {
    let e = JSONEncoder()
    configure(e)
    return e
}

// MARK: - Request

@Suite("Request")
struct RequestTests {
    @Test func pathStripsQuery() {
        #expect(Request(method: .GET, uri: "/search?q=swift", body: Data()).path == "/search")
    }

    @Test func pathNoQuery() {
        #expect(Request(method: .GET, uri: "/albums/42", body: Data()).path == "/albums/42")
    }

    @Test func pathRoot() {
        #expect(Request(method: .GET, uri: "/", body: Data()).path == "/")
    }

    @Test func queryParamsSingle() {
        let params = Request(method: .GET, uri: "/items?page=2", body: Data()).queryParams
        #expect(params == ["page": "2"])
    }

    @Test func queryParamsMultiple() {
        let params = Request(method: .GET, uri: "/items?page=1&limit=10", body: Data()).queryParams
        #expect(params["page"] == "1")
        #expect(params["limit"] == "10")
    }

    @Test func queryParamsEmpty() {
        #expect(Request(method: .GET, uri: "/items", body: Data()).queryParams.isEmpty)
    }

    @Test func queryParamsPercentDecoded() {
        let params = Request(method: .GET, uri: "/search?q=hello%20world", body: Data()).queryParams
        #expect(params["q"] == "hello world")
    }

    @Test func decodeBody_success() throws {
        struct Item: Codable, Equatable { let name: String }
        let body = Data(#"{"name":"test"}"#.utf8)
        let result = Request(method: .POST, uri: "/", body: body).decodeBody(as: Item.self).runReader(JSONDecoder())
        #expect(try result.get() == Item(name: "test"))
    }

    @Test func decodeBody_failure() {
        #expect(Request(method: .POST, uri: "/", body: Data("bad".utf8)).decodeBody(as: Int.self).runReader(JSONDecoder()).isFailure)
    }

    @Test func decodeBody_emptyBodyFails() {
        #expect(Request(method: .POST, uri: "/", body: Data()).decodeBody(as: [String: String].self).runReader(JSONDecoder()).isFailure)
    }
}

// MARK: - Response

@Suite("Response")
struct ResponseTests {
    @Test func defaultInit() {
        let r = Response()
        #expect(r.status == .ok)
        #expect(r.headers.isEmpty)
        #expect(r.body.isEmpty)
    }
}

// MARK: - ResponseError

@Suite("ResponseError")
struct ResponseErrorTests {
    @Test func notFound() {
        #expect(ResponseError.notFound.status == .notFound)
    }

    @Test func badRequest_body() {
        let e = ResponseError.badRequest("missing field")
        #expect(e.status == .badRequest)
        #expect(String(data: e.body, encoding: .utf8) == "missing field")
    }

    @Test func serverError_body() {
        let e = ResponseError.serverError("oops")
        #expect(e.status == .internalServerError)
        #expect(String(data: e.body, encoding: .utf8) == "oops")
    }

    @Test func encodedJson() throws {
        struct Payload: Codable { let code: Int }
        let e = ResponseError.json(Payload(code: 42), encoder: jsonEncoder(), status: .unprocessableEntity)
        #expect(e.status == .unprocessableEntity)
        #expect(e.headers.contains { $0 == ("Content-Type", "application/json") })
        #expect(try JSONDecoder().decode(Payload.self, from: e.body).code == 42)
    }

    @Test func encodedHtml() {
        let e = ResponseError.html("<b>bad</b>", status: .badRequest)
        #expect(e.status == .badRequest)
        #expect(String(data: e.body, encoding: .utf8) == "<b>bad</b>")
    }
}

// MARK: - Result<Response, ResponseError> factories

@Suite("ResultResponse")
struct ResultResponseTests {
    @Test func html_encodesUTF8() throws {
        let r = try Result<Response, ResponseError>.html("<h1>Hi</h1>").get()
        #expect(r.status == .ok)
        #expect(r.headers.contains { $0 == ("Content-Type", "text/html; charset=utf-8") })
        #expect(String(data: r.body, encoding: .utf8) == "<h1>Hi</h1>")
    }

    @Test func html_customStatus() throws {
        #expect(try Result<Response, ResponseError>.html("x", status: .notFound).get().status == .notFound)
    }

    @Test func json_encodesValue() throws {
        struct Point: Codable { let x: Int; let y: Int }
        let r = try Result<Response, ResponseError>.json(Point(x: 1, y: 2), encoder: JSONEncoder()).get()
        #expect(r.status == .ok)
        #expect(r.headers.contains { $0 == ("Content-Type", "application/json") })
        let decoded = try JSONDecoder().decode(Point.self, from: r.body)
        #expect(decoded.x == 1 && decoded.y == 2)
    }

    @Test func json_customStatus() throws {
        struct S: Encodable { let k: String }
        #expect(try Result<Response, ResponseError>.json(S(k: "v"), encoder: JSONEncoder(), status: .created).get().status == .created)
    }

    @Test func json_sortedKeys() throws {
        let r = try Result<Response, ResponseError>.json(["b": 2, "a": 1], encoder: jsonEncoder { $0.outputFormatting = .sortedKeys }).get()
        let raw = String(data: r.body, encoding: .utf8) ?? ""
        let aRange = try #require(raw.range(of: "\"a\""))
        let bRange = try #require(raw.range(of: "\"b\""))
        #expect(aRange.lowerBound < bRange.lowerBound)
    }

    @Test func raw_isIdentity() throws {
        let data = Data([0x01, 0x02, 0x03])
        #expect(try Result<Response, ResponseError>.raw(data).get().body == data)
    }

    @Test func image_jpeg() throws {
        let data = Data([0xFF, 0xD8])
        let r = try Result<Response, ResponseError>.image(data).get()
        #expect(r.status == .ok)
        #expect(r.headers.contains { $0 == ("Content-Type", "image/jpeg") })
        #expect(r.body == data)
    }

    @Test func image_customMimeType() throws {
        let r = try Result<Response, ResponseError>.image(Data(), mimeType: "image/png").get()
        #expect(r.headers.contains { $0 == ("Content-Type", "image/png") })
    }
}

// MARK: - matchPath

@Suite("matchPath")
struct MatchPathTests {
    @Test func exactMatch() {
        #expect(matchPath("/a/b", against: "/a/b")?.isEmpty == true)
    }

    @Test func capturesSingleParam() {
        #expect(matchPath("/users/42", against: "/users/:id") == ["id": "42"])
    }

    @Test func capturesMultipleParams() {
        #expect(matchPath("/albums/5/photos/99", against: "/albums/:albumId/photos/:photoId")
            == ["albumId": "5", "photoId": "99"])
    }

    @Test func noMatchSegmentCountMismatch() {
        #expect(matchPath("/a", against: "/a/b") == nil)
    }

    @Test func noMatchDifferentLiteral() {
        #expect(matchPath("/a", against: "/b") == nil)
    }
}

// MARK: - Route

@Suite("Route")
struct RouteTests {
    private func req(_ method: HTTPMethod, _ uri: String) -> Request {
        Request(method: method, uri: uri, body: Data())
    }

    private let factory: DictionaryDecoderFactory = StringKeyValueDecoder(params: [:])

    private func match<U: Decodable, Q: Decodable>(_ route: Route<U, Q>, _ request: Request) -> Result<MatchedRoute<U, Q>, ResponseError> {
        route.match(request).runReader(factory)
    }

    @Test func matchesMethodAndPath() {
        #expect(match(Route<Empty, Empty>(.GET, "/ping"), req(.GET, "/ping")).isSuccess)
    }

    @Test func rejectsWrongMethod() {
        let result = match(Route<Empty, Empty>(.GET, "/ping"), req(.POST, "/ping"))
        guard case let .failure(e) = result else { Issue.record("Expected .failure"); return }
        #expect(e.status == .notFound)
    }

    @Test func rejectsWrongPath() {
        let result = match(Route<Empty, Empty>(.GET, "/ping"), req(.GET, "/pong"))
        guard case let .failure(e) = result else { Issue.record("Expected .failure"); return }
        #expect(e.status == .notFound)
    }

    @Test func decodesURLParams() {
        struct UserParams: Decodable { let id: String }
        let route = Route<UserParams, Empty>(.GET, "/users/:id")
        guard case let .success(mr) = match(route, req(.GET, "/users/42")) else {
            Issue.record("Expected .success"); return
        }
        #expect(mr.urlParams.id == "42")
    }

    @Test func returnsNotFoundOnURLParamTypeMismatch() {
        struct UserParams: Decodable { let id: Int }
        let result = match(Route<UserParams, Empty>(.GET, "/users/:id"), req(.GET, "/users/abc"))
        guard case let .failure(e) = result else { Issue.record("Expected .failure"); return }
        #expect(e.status == .notFound)
    }

    @Test func returnsErrorOnMissingRequiredQueryParam() {
        struct Q: Decodable { let page: Int }
        guard case let .failure(e) = match(Route<Empty, Q>(.GET, "/items"), req(.GET, "/items")) else {
            Issue.record("Expected .failure"); return
        }
        #expect(e.status == .badRequest)
    }

    @Test func decodesOptionalQueryParam() {
        struct Q: Decodable { let page: Int? }
        #expect(match(Route<Empty, Q>(.GET, "/items"), req(.GET, "/items")).isSuccess)
    }
}

// MARK: - Router

@Suite("Router")
struct RouterTests {
    private func req(_ method: HTTPMethod, _ uri: String, body: Data = Data()) -> Request {
        Request(method: method, uri: uri, body: body)
    }

    @Test func notFoundForEmptyRouter() async {
        #expect(await Router<Void>.empty.handle(req(.GET, "/anything")).provide(()).run().response.status == .notFound)
    }

    @Test func matchesRegisteredRoute() async {
        let router = when(get("/ping") >=> ignoreBody() >=> response { _ in .html("pong") }, injecting: Void.self)
        #expect(await router.handle(req(.GET, "/ping")).provide(()).run().response.status == .ok)
    }

    @Test func returnsNotFoundForUnregisteredPath() async {
        let router = when(get("/ping") >=> ignoreBody() >=> response { _ in .html("pong") }, injecting: Void.self)
        #expect(await router.handle(req(.GET, "/other")).provide(()).run().response.status == .notFound)
    }

    @Test func matchesFirstMatchingRoute() async {
        let routerA = when(get("/a") >=> ignoreBody() >=> response { _ in .html("A") }, injecting: Void.self)
        let routerB = when(get("/b") >=> ignoreBody() >=> response { _ in .html("B") }, injecting: Void.self)
        let h = (routerA <|> routerB).handle
        #expect(String(data: (await h(req(.GET, "/a")).provide(()).run()).response.body, encoding: .utf8) == "A")
        #expect(String(data: (await h(req(.GET, "/b")).provide(()).run()).response.body, encoding: .utf8) == "B")
    }

    @Test func emptyIsIdentityForAlt() async {
        let router = when(get("/a") >=> ignoreBody() >=> response { _ in .html("A") }, injecting: Void.self)
        for candidate in [Router<Void>.empty <|> router, router <|> Router<Void>.empty] {
            let body = (await candidate.handle(req(.GET, "/a")).provide(()).run()).response.body
            #expect(String(data: body, encoding: .utf8) == "A")
        }
    }

    @Test func altIsAssociative() async {
        let routers = ["a", "b", "c"].map { name in
            when(get("/\(name)") >=> ignoreBody() >=> response { _ in .html(name) }, injecting: Void.self)
        }
        let left = (routers[0] <|> routers[1]) <|> routers[2]
        let right = routers[0] <|> (routers[1] <|> routers[2])
        for path in ["/a", "/b", "/c", "/d"] {
            let l = await left.handle(req(.GET, path)).provide(()).run().response
            let r = await right.handle(req(.GET, path)).provide(()).run().response
            #expect(l.status == r.status)
            #expect(l.body == r.body)
        }
    }

    @Test func nonNotFoundFailureDoesNotFallThrough() async {
        let failing = when(
            get("/x") >=> ignoreBody() >=> response { (_: TypedRequest<Empty, Empty, Empty>) in .failure(.badRequest("no")) },
            injecting: Void.self
        )
        let fallback = when(get("/x") >=> ignoreBody() >=> response { _ in .html("fallback") }, injecting: Void.self)
        #expect(await (failing <|> fallback).handle(req(.GET, "/x")).provide(()).run().response.status == .badRequest)
    }

    @Test func decodesURLParams() async {
        struct UserParams: Decodable, Sendable { let id: String }
        struct Env: HasDictionaryDecoderFactory, Sendable {
            var dictionaryDecoderFactory: DictionaryDecoderFactory { StringKeyValueDecoder(params: [:]) }
        }
        final class Box: @unchecked Sendable { var value: String? }
        let box = Box()
        let router = when(
            get("/users/:id", params: .decode(UserParams.self, using: \.dictionaryDecoderFactory))
                >=> ignoreBody()
                >=> response { (typedReq: TypedRequest<UserParams, Empty, Empty>) -> Result<Response, ResponseError> in
                    box.value = typedReq.urlParams.id
                    return .html("ok")
                },
            injecting: Env.self
        )
        _ = await router.handle(req(.GET, "/users/42")).provide(Env()).run()
        #expect(box.value == "42")
    }

    @Test func decodesBody() async {
        struct Body: Decodable { let name: String }
        struct Resp: Codable { let echo: String }
        struct Env: Sendable { let decoder: JSONDecoder }
        let router = when(
            post("/echo")
                >=> decodeBody(using: \.decoder)
                >=> response { (typedReq: TypedRequest<Empty, Empty, Body>) in
                    .json(Resp(echo: typedReq.body.name), encoder: JSONEncoder())
                },
            injecting: Env.self
        )
        let response = await router.handle(
            req(.POST, "/echo", body: Data(#"{"name":"hello"}"#.utf8))
        )
        .provide(Env(decoder: JSONDecoder()))
        .run()
        .response
        let decoded = try? JSONDecoder().decode(Resp.self, from: response.body)
        #expect(decoded?.echo == "hello")
    }

    @Test func asyncHandlerViaPublisherFuture() async {
        let router = when(get("/async") >=> ignoreBody() >=> response { _ in Publisher.future { .html("async") } }, injecting: Void.self)
        #expect(
            String(data: (await router.handle(req(.GET, "/async")).provide(()).run()).response.body, encoding: .utf8) == "async"
        )
    }

    @Test func asyncHandlerViaPublisher() async {
        let router = when(
            get("/pub")
                >=> ignoreBody()
                >=> response { (_: TypedRequest<Empty, Empty, Empty>) in
                    Publisher.pure(Result<Response, ResponseError>.html("pub").response)
                },
            injecting: Void.self
        )
        #expect(
            String(data: (await router.handle(req(.GET, "/pub")).provide(()).run()).response.body, encoding: .utf8) == "pub"
        )
    }

    @Test func handlerReceivesEnvironment() async {
        struct Env: Sendable { let greeting: String }
        let router = when(
            get("/hello") >=> ignoreBody() >=> response { _, env in .html(env.greeting) },
            injecting: Env.self
        )
        let response = await router.handle(req(.GET, "/hello")).provide(Env(greeting: "hi there")).run().response
        #expect(String(data: response.body, encoding: .utf8) == "hi there")
    }
}

// MARK: - NIOServer

@Suite("NIOServer")
struct NIOServerTests {
    @Test func httpServerStart_returnsReaderOverEnv() {
        let _: Reader<Void, Result<Void, Error>> = HTTPServer.start(port: 0, router: Router<Void>.empty)
        #expect(Bool(true))
    }

    // NIO's syncShutdownGracefully can hang on Linux even for a failed bind; skip all
    // tests that call runReader (and thus spin up an EventLoopGroup) on Linux.
    #if !os(Linux)
    @Test func httpServerStart_failsOnOutOfRangePort() {
        #expect(HTTPServer.start(host: "127.0.0.1", port: 99_999, router: Router<Void>.empty).runReader(()).isFailure)
    }

    // URLSession on Linux (FoundationNetworking) ignores timeoutInterval and hangs forever;
    // Swift Testing's .timeLimit is also not enforced on Linux.
    @Test(.timeLimit(.minutes(1)))
    func httpServerStart_respondsToRequest() async throws {
        let port = 18_091
        let frozenRouter = when(
            get("/hello") >=> ignoreBody() >=> response { req in .html("OK:\(req.raw.path)") },
            injecting: Void.self
        )
        Thread.detachNewThread {
            _ = HTTPServer.start(port: port, router: frozenRouter).runReader(())
        }
        try await Task.sleep(for: .milliseconds(300))

        // swiftlint:disable:next force_unwrapping
        var urlRequest = URLRequest(url: URL(string: "http://127.0.0.1:\(port)/hello")!)
        urlRequest.timeoutInterval = 5
        let (data, response) = try await URLSession.shared.data(for: urlRequest)
        #expect((response as? HTTPURLResponse)?.statusCode == 200)
        #expect(String(data: data, encoding: .utf8) == "OK:/hello")
    }

    @Test(.timeLimit(.minutes(1)))
    func httpServerStart_routesRequests() async throws {
        let port = 18_092
        struct EchoBody: Decodable { let message: String }
        struct EchoResp: Codable { let message: String }
        struct Env: Sendable { let decoder: JSONDecoder }

        let frozenRouter: Router<Env> =
            when(get("/ping") >=> ignoreBody() >=> response { _ in .html("pong") }, injecting: Env.self)
            <|> when(
                post("/echo")
                    >=> decodeBody(using: \.decoder)
                    >=> response { (req: TypedRequest<Empty, Empty, EchoBody>) in
                        .json(EchoResp(message: req.body.message), encoder: JSONEncoder())
                    },
                injecting: Env.self
            )
        Thread.detachNewThread {
            _ = HTTPServer.start(port: port, router: frozenRouter).runReader(Env(decoder: JSONDecoder()))
        }
        try await Task.sleep(for: .milliseconds(300))

        // swiftlint:disable:next force_unwrapping
        let (pingData, pingResp) = try await URLSession.shared.data(from: URL(string: "http://127.0.0.1:\(port)/ping")!)
        #expect((pingResp as? HTTPURLResponse)?.statusCode == 200)
        #expect(String(data: pingData, encoding: .utf8) == "pong")

        // swiftlint:disable:next force_unwrapping
        var echoReq = URLRequest(url: URL(string: "http://127.0.0.1:\(port)/echo")!)
        echoReq.httpMethod = "POST"
        echoReq.httpBody = Data(#"{"message":"hello"}"#.utf8)
        let (echoData, _) = try await URLSession.shared.data(for: echoReq)
        #expect(try JSONDecoder().decode(EchoResp.self, from: echoData).message == "hello")

        // swiftlint:disable:next force_unwrapping
        let (_, notFoundResp) = try await URLSession.shared.data(from: URL(string: "http://127.0.0.1:\(port)/missing")!)
        #expect((notFoundResp as? HTTPURLResponse)?.statusCode == 404)
    }
    #endif
}
#endif
