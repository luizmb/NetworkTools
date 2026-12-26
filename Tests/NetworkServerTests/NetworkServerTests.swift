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
import HTTPRouting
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
    @Test func headerIgnoresCaseAndTakesTheFirst() {
        let request = Request(method: .GET, uri: "/", headers: [("X-Tag", "a"), ("x-tag", "b")], body: Data())
        #expect(request.header("x-TAG") == "a")
        #expect(request.headers.map(\.1) == ["a", "b"])
        #expect(request.header("Cookie") == nil)
    }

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
        let result = Request(method: .POST, uri: "/", body: body).decodeBody(as: Item.self).run(JSONDecoder())
        #expect(try result.get() == Item(name: "test"))
    }

    @Test func decodeBody_failure() {
        #expect(Request(method: .POST, uri: "/", body: Data("bad".utf8)).decodeBody(as: Int.self).run(JSONDecoder()).isFailure)
    }

    @Test func decodeBody_emptyBodyFails() {
        #expect(Request(method: .POST, uri: "/", body: Data()).decodeBody(as: [String: String].self).run(JSONDecoder()).isFailure)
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

// MARK: - Router

private let ping = Route.get.path("ping").end
private func page(_ name: String) -> Route<Void> { Route.get.path(name).end }

@Suite("Router")
struct RouterTests {
    private func req(_ method: HTTPMethod, _ uri: String, body: Data = Data()) -> Request {
        Request(method: method, uri: uri, body: body)
    }

    private func body(_ router: Router<Void>, _ uri: String) async -> String? {
        String(data: (await router.handle(req(.GET, uri)).provide(()).run()).response.body, encoding: .utf8)
    }

    @Test func notFoundForEmptyRouter() async {
        #expect(await Router<Void>.empty.handle(req(.GET, "/anything")).provide(()).run().response.status == .notFound)
    }

    @Test func matchesRegisteredRoute() async {
        let router = Router<Void>.route(ping) { _, _ in .html("pong") }
        #expect(await router.handle(req(.GET, "/ping")).provide(()).run().response.status == .ok)
    }

    @Test func returnsNotFoundForUnregisteredPathOrMethod() async {
        let router = Router<Void>.route(ping) { _, _ in .html("pong") }
        #expect(await router.handle(req(.GET, "/other")).provide(()).run().response.status == .notFound)
        #expect(await router.handle(req(.POST, "/ping")).provide(()).run().response.status == .notFound)
    }

    @Test func matchesFirstMatchingRoute() async {
        let router = Router<Void>.route(page("a")) { _, _ in .html("A") } <|> Router<Void>.route(page("b")) { _, _ in .html("B") }
        #expect(await body(router, "/a") == "A")
        #expect(await body(router, "/b") == "B")
    }

    @Test func emptyIsIdentityForAlt() async {
        let router = Router<Void>.route(page("a")) { _, _ in .html("A") }
        for candidate in [Router<Void>.empty <|> router, router <|> Router<Void>.empty] {
            #expect(await body(candidate, "/a") == "A")
        }
    }

    @Test func altIsAssociative() async {
        let routers = ["a", "b", "c"].map { name in Router<Void>.route(page(name)) { _, _ in .html(name) } }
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
        let failing = Router<Void>.route(page("x")) { _, _ in .failure(.badRequest("no")) }
        let fallback = Router<Void>.route(page("x")) { _, _ in .html("fallback") }
        #expect(await (failing <|> fallback).handle(req(.GET, "/x")).provide(()).run().response.status == .badRequest)
    }

    @Test func handlerReceivesTheMatchedValue() async {
        let user = Route.get.path("users").capture(Route<Int>.segment).end
        let router = Router<Void>.route(user) { id, _ in .html("user \(id + 1)") }
        #expect(await body(router, "/users/41") == "user 42")
        #expect(await router.handle(req(.GET, "/users/abc")).provide(()).run().response.status == .notFound)
    }

    @Test func decodesBody() async {
        struct Body: Decodable, Sendable { let name: String }
        struct Resp: Codable { let echo: String }
        let echo = Route.post.path("echo").end
        let router = Router<JSONDecoder>.route(echo) { _, request in
            request.decodeBody(as: Body.self)
                .contramap { $0 as DataDecoderFactory }
                .map { decoded in
                    Publisher.future {
                        decoded.mapError { ResponseError.badRequest($0.localizedDescription) }
                            .flatMap { Result<Response, ResponseError>.json(Resp(echo: $0.name), encoder: JSONEncoder()) }
                    }
                }
        }
        let response = await router.handle(req(.POST, "/echo", body: Data(#"{"name":"hello"}"#.utf8)))
            .provide(JSONDecoder())
            .run()
            .response
        #expect((try? JSONDecoder().decode(Resp.self, from: response.body))?.echo == "hello")
    }

    @Test func asyncHandlerViaPublisher() async {
        let router = Router<Void>.route(page("pub")) { _, _ in
            Reader { _ in Publisher.pure(Result<Response, ResponseError>.html("pub").response) }
        }
        #expect(await body(router, "/pub") == "pub")
    }

    @Test func handlerReceivesEnvironment() async {
        struct Env: Sendable { let greeting: String }
        let router = Router<Env>.route(page("hello")) { _, _ in Reader { env in Publisher.future { .html(env.greeting) } } }
        let response = await router.handle(req(.GET, "/hello")).provide(Env(greeting: "hi there")).run().response
        #expect(String(data: response.body, encoding: .utf8) == "hi there")
    }

    @Test func contramapReadsALargerEnvironment() async {
        struct World: Sendable { let greeting: String }
        let router = Router<String>.route(page("hello")) { _, _ in Reader { greeting in Publisher.future { .html(greeting) } } }
            .contramap(\World.greeting)
        let response = await router.handle(req(.GET, "/hello")).provide(World(greeting: "hey")).run().response
        #expect(String(data: response.body, encoding: .utf8) == "hey")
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
        #expect(HTTPServer.start(host: "127.0.0.1", port: 99_999, router: Router<Void>.empty).run(()).isFailure)
    }

    // URLSession on Linux (FoundationNetworking) ignores timeoutInterval and hangs forever;
    // Swift Testing's .timeLimit is also not enforced on Linux.
    @Test(.timeLimit(.minutes(1)))
    func httpServerStart_respondsToRequest() async throws {
        let port = 18_091
        let frozenRouter = Router<Void>.route(Route.get.path("hello").end) { _, req in .html("OK:\(req.path)") }
        Thread.detachNewThread {
            _ = HTTPServer.start(port: port, router: frozenRouter).run(())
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
        struct EchoBody: Decodable, Sendable { let message: String }
        struct EchoResp: Codable { let message: String }
        struct Env: Sendable { let decoder: JSONDecoder }

        let frozenRouter =
            Router<Env>.route(Route.get.path("ping").end) { _, _ in .html("pong") }
                <|> Router<Env>.route(Route.post.path("echo").end) { _, req in
                    Reader { env in
                        Publisher.future {
                            req.decodeBody(as: EchoBody.self)
                                .run(env.decoder)
                                .mapError { ResponseError.badRequest($0.localizedDescription) }
                                .flatMap { .json(EchoResp(message: $0.message), encoder: JSONEncoder()) }
                        }
                    }
                }
        Thread.detachNewThread {
            _ = HTTPServer.start(port: port, router: frozenRouter).run(Env(decoder: JSONDecoder()))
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

    @Test(.timeLimit(.minutes(1)))
    func httpServerServe_listensOnTheBoundPortAndStopsWhenCancelled() async throws {
        let router = Router<Void>.route(Route.get.path("hello").end) { _, _ in .html("served") }
        let (listening, events) = AsyncStream<HTTPServerListening>.makeStream()
        let subscription = HTTPServer.serve(port: 0, router: router)
            .run(())
            .sink(receiveCompletion: { _ in events.finish() }, receiveValue: { events.yield($0) })
        var iterator = listening.makeAsyncIterator()
        let bound = try #require(await iterator.next())
        #expect(bound.host == "127.0.0.1")
        #expect(bound.port > 0)

        var request = try URLRequest(url: #require(URL(string: "http://127.0.0.1:\(bound.port)/hello")))
        request.timeoutInterval = 5
        let (data, response) = try await URLSession.shared.data(for: request)
        #expect((response as? HTTPURLResponse)?.statusCode == 200)
        #expect(String(data: data, encoding: .utf8) == "served")

        subscription.cancel()
        #expect(await refuses(request))
    }

    @Test(.timeLimit(.minutes(1)))
    func httpServerServe_passesRequestHeadersToTheHandler() async throws {
        let router = Router<Void>.route(Route.get.path("echo").end) { _, request in .html(request.header("x-echo") ?? "missing") }
        let (listening, events) = AsyncStream<HTTPServerListening>.makeStream()
        let subscription = HTTPServer.serve(port: 0, router: router)
            .run(())
            .sink(receiveCompletion: { _ in events.finish() }, receiveValue: { events.yield($0) })
        var iterator = listening.makeAsyncIterator()
        let bound = try #require(await iterator.next())

        var request = try URLRequest(url: #require(URL(string: "http://127.0.0.1:\(bound.port)/echo")))
        request.timeoutInterval = 5
        request.setValue("hello", forHTTPHeaderField: "X-Echo")
        let (data, _) = try await URLSession.shared.data(for: request)
        #expect(String(data: data, encoding: .utf8) == "hello")
        subscription.cancel()
    }

    @Test(.timeLimit(.minutes(1)))
    func httpServerServe_failsWhenThePortCantBeBound() async {
        let (ended, events) = AsyncStream<HTTPServerError?>.makeStream()
        let subscription = HTTPServer.serve(port: 99_999, router: Router<Void>.empty)
            .run(())
            .sink(
                receiveCompletion: { completion in
                    if case let .failure(error) = completion { events.yield(error) } else { events.yield(nil) }
                    events.finish()
                },
                receiveValue: { _ in }
            )
        var iterator = ended.makeAsyncIterator()
        let error = await iterator.next()
        #expect(error.flatMap { $0 }.map { if case .bindFailed = $0 { true } else { false } } == true)
        subscription.cancel()
    }

    /// Whether the server stops answering within a few tries: closing the channel takes a moment.
    private func refuses(_ request: URLRequest) async -> Bool {
        for _ in 0 ..< 20 {
            do {
                _ = try await URLSession.shared.data(for: request)
                try? await Task.sleep(for: .milliseconds(100))
            } catch {
                return true
            }
        }
        return false
    }
    #endif
}
#endif
