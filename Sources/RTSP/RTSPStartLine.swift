// SPDX-License-Identifier: Apache-2.0

import Core
import FP
import FPMacros

/// The first line of an RTSP (or HTTP) message: a request line or a status line (RFC 2326 §6.1,
/// §7.1).
@Prisms([.prisms])
public enum RTSPStartLine: Sendable, Hashable {
    /// `<method> <uri> <version>`, e.g. `DESCRIBE rtsp://speaker.local/1 RTSP/1.0`.
    case request(method: String, uri: String, version: String)
    /// `<version> <code> <reason>`, e.g. `RTSP/1.0 200 OK`. The reason may be empty or hold spaces.
    case status(version: String, code: Int, reason: String)
}

public extension RTSPCodec {
    /// The start line in both directions, from one description: a status line when it begins with
    /// `RTSP/` or `HTTP/`, otherwise a request line.
    ///
    /// ```swift
    /// RTSPCodec.startLine.parseAll("RTSP/1.0 200 OK")   // .success(.status(version: "RTSP/1.0", code: 200, reason: "OK"))
    /// RTSPCodec.startLine.print(.request(method: "OPTIONS", uri: "*", version: "RTSP/1.0"))
    ///                                                   // .success("OPTIONS * RTSP/1.0")
    /// ```
    static let startLine: TextCodec<RTSPStartLine> = .oneOf(RTSPLine.statusLine, RTSPLine.requestLine)
}

/// The pieces of a start line.
enum RTSPLine {
    /// One or more characters other than a space or a line break.
    static let token: TextCodec<String> = .string { $0 != " " && !$0.isNewline }
        .map(nonEmpty, expecting: "a token")

    static let space = TextCodec<Void>.literal(" ")

    /// A protocol version, such as `RTSP/1.0`: the token a status line starts with.
    static let version: TextCodec<String> = token.map(
        PartialIso<String, String, Refused>(apply: isVersion, unapply: isVersion),
        expecting: "a version such as RTSP/1.0"
    )

    /// A three-digit status code.
    static let code: TextCodec<Int> = .integer().map(
        PartialIso<Int, Int, Refused>(apply: isStatusCode, unapply: isStatusCode),
        expecting: "a status code from 100 to 999"
    )

    /// The rest of the line.
    static let reason: TextCodec<String> = .string { !$0.isNewline }

    /// Committed once the version is read: `RTSP/1.0 abc OK` is a malformed status line, not a request.
    static let statusLine: TextCodec<RTSPStartLine> = version
        .attempt()
        .seqLeft(space)
        .zip(code.seqLeft(space))
        .zip(reason)
        .seqLeft(.end)
        .map(
            PartialIso<((String, Int), String), RTSPStartLine, ParseError<String.Index>>(
                apply: { .success(.status(version: $0.0.0, code: $0.0.1, reason: $0.1)) },
                unapply: { line in
                    RTSPStartLine.prism.status.preview(line)
                        .map { .success((($0.0, $0.1), $0.2)) } ?? .failure(ParseError(expected: ["a status line"]))
                }
            )
        )

    static let requestLine: TextCodec<RTSPStartLine> = token.seqLeft(space)
        .zip(token.seqLeft(space))
        .zip(token)
        .seqLeft(.end)
        .map(
            PartialIso<((String, String), String), RTSPStartLine, ParseError<String.Index>>(
                apply: { .success(.request(method: $0.0.0, uri: $0.0.1, version: $0.1)) },
                unapply: { line in
                    RTSPStartLine.prism.request.preview(line)
                        .map { .success((($0.0, $0.1), $0.2)) } ?? .failure(ParseError(expected: ["a request line"]))
                }
            )
        )

    static let nonEmpty = PartialIso<String, String, Refused>(apply: notEmpty, unapply: notEmpty)

    @Sendable static func notEmpty(_ text: String) -> Result<String, Refused> {
        text.isEmpty ? .failure(Refused()) : .success(text)
    }

    @Sendable static func isVersion(_ text: String) -> Result<String, Refused> {
        text.hasPrefix("RTSP/") || text.hasPrefix("HTTP/") ? .success(text) : .failure(Refused())
    }

    @Sendable static func isStatusCode(_ code: Int) -> Result<Int, Refused> {
        (100 ... 999).contains(code) ? .success(code) : .failure(Refused())
    }
}

/// A partial iso's refusal: `map(_:expecting:)` turns it into a `ParseError` naming what was expected.
struct Refused: Error {}
