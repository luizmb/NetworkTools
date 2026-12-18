// SPDX-License-Identifier: Apache-2.0

import FP
import FPMacros

/// One header line.
@Lenses(init: .public)
public struct RTSPHeader: Sendable, Hashable {
    /// The name, compared without regard to case.
    public let name: String
    /// The value, without leading or trailing spaces.
    public let value: String
}

/// A message's header lines, in order. Names are compared without regard to case.
public struct RTSPHeaders: Sendable, Hashable, ExpressibleByDictionaryLiteral {
    /// The lines, in order.
    public let fields: [RTSPHeader]

    /// Creates headers from lines.
    /// - Parameter fields: The lines, in order.
    public init(_ fields: [RTSPHeader]) {
        self.fields = fields
    }

    public init(dictionaryLiteral elements: (String, String)...) {
        fields = elements.map(RTSPHeader.init)
    }

    /// The value of the first line called `name`.
    public subscript(name: String) -> String? {
        fields.first { $0.name.lowercased() == name.lowercased() }?.value
    }

    /// The headers with every line called `name` removed.
    /// - Parameter name: The name to remove.
    /// - Returns: The remaining headers.
    public func removing(_ name: String) -> RTSPHeaders {
        RTSPHeaders(fields.filter { $0.name.lowercased() != name.lowercased() })
    }

    /// The headers with `name` set to `value`: the first line of that name replaced (others
    /// removed), or a new line at the end.
    /// - Parameters:
    ///   - name: The name.
    ///   - value: The value.
    /// - Returns: The updated headers.
    public func setting(_ name: String, to value: String) -> RTSPHeaders {
        let index = fields.firstIndex { $0.name.lowercased() == name.lowercased() } ?? fields.count
        let others = removing(name).fields
        let position = min(index, others.count)
        return RTSPHeaders(Array(others[..<position]) + [RTSPHeader(name: name, value: value)] + others[position...])
    }

    /// The headers with every line of `other` set, in `other`'s order.
    /// - Parameter other: The lines to set.
    /// - Returns: The merged headers.
    public func merging(_ other: RTSPHeaders) -> RTSPHeaders {
        other.fields.reduce(self) { $0.setting($1.name, to: $1.value) }
    }
}

/// An RTSP request method. Any token is allowed; AirPlay uses its own (`POST`, `GET`, `FLUSH`…).
public struct RTSPMethod: RawRepresentable, Sendable, Hashable, ExpressibleByStringLiteral {
    public let rawValue: String

    public init(rawValue: String) {
        self.rawValue = rawValue
    }

    public init(stringLiteral value: String) {
        rawValue = value
    }

    public static let options: RTSPMethod = "OPTIONS"
    public static let describe: RTSPMethod = "DESCRIBE"
    public static let announce: RTSPMethod = "ANNOUNCE"
    public static let setup: RTSPMethod = "SETUP"
    public static let record: RTSPMethod = "RECORD"
    public static let play: RTSPMethod = "PLAY"
    public static let pause: RTSPMethod = "PAUSE"
    public static let teardown: RTSPMethod = "TEARDOWN"
    public static let getParameter: RTSPMethod = "GET_PARAMETER"
    public static let setParameter: RTSPMethod = "SET_PARAMETER"
    public static let flush: RTSPMethod = "FLUSH"
    public static let get: RTSPMethod = "GET"
    public static let post: RTSPMethod = "POST"
}

/// An RTSP request (RFC 2326 §6). `Content-Length` is never among the headers: the codec writes
/// it from the body and drops it when reading.
@Lenses(.lensesOnly)
public struct RTSPRequest: Sendable, Hashable {
    /// The method.
    public let method: RTSPMethod
    /// The request URI: an `rtsp://` URL, `*`, or a path such as `/pair-setup`.
    public let uri: String
    /// The protocol version, `RTSP/1.0` (AirPlay also accepts `HTTP/1.1` on the same port).
    public let version: String
    /// The header lines.
    public let headers: RTSPHeaders
    /// The body; empty when there is none.
    public let body: [UInt8]

    /// Creates a request.
    /// - Parameters:
    ///   - method: The method.
    ///   - uri: The request URI.
    ///   - version: The protocol version.
    ///   - headers: The header lines.
    ///   - body: The body.
    public init(method: RTSPMethod, uri: String, version: String = "RTSP/1.0", headers: RTSPHeaders = [:], body: [UInt8] = []) {
        self.method = method
        self.uri = uri
        self.version = version
        self.headers = headers
        self.body = body
    }
}

/// An RTSP response (RFC 2326 §7). `Content-Length` is never among the headers, as for requests.
@Lenses(.lensesOnly)
public struct RTSPResponse: Sendable, Hashable {
    /// The protocol version.
    public let version: String
    /// The status code, e.g. 200.
    public let statusCode: Int
    /// The reason phrase, e.g. `OK`.
    public let reason: String
    /// The header lines.
    public let headers: RTSPHeaders
    /// The body; empty when there is none.
    public let body: [UInt8]

    /// Creates a response.
    /// - Parameters:
    ///   - version: The protocol version.
    ///   - statusCode: The status code.
    ///   - reason: The reason phrase.
    ///   - headers: The header lines.
    ///   - body: The body.
    public init(version: String = "RTSP/1.0", statusCode: Int, reason: String, headers: RTSPHeaders = [:], body: [UInt8] = []) {
        self.version = version
        self.statusCode = statusCode
        self.reason = reason
        self.headers = headers
        self.body = body
    }
}

public extension RTSPResponse {
    /// The `CSeq` header, as a number.
    var cseq: Int? { headers["CSeq"].flatMap(Int.init) }
}

/// A request or a response: either can arrive on an RTSP connection.
@Prisms([.prisms])
public enum RTSPMessage: Sendable, Hashable {
    /// A request.
    case request(RTSPRequest)
    /// A response.
    case response(RTSPResponse)
}
