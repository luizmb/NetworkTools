// SPDX-License-Identifier: Apache-2.0

import Core
import Foundation
import FP

/// Why bytes are not an RTSP message.
public enum RTSPDecodingError: Error, Sendable, Hashable {
    /// The start line is neither `<method> <uri> <version>` nor `<version> <code> <reason>`.
    case malformedStartLine(String)
    /// A header line has no colon, or isn't valid UTF-8.
    case malformedHeader(String)
    /// `Content-Length` isn't a non-negative number.
    case invalidContentLength(String)
    /// The bytes after the body's end, or the body is shorter than `Content-Length`.
    case lengthMismatch(expected: Int, available: Int)
    /// The head isn't valid UTF-8.
    case invalidText
}

/// Why a message can't be written.
public enum RTSPEncodingError: Error, Sendable, Hashable {
    /// The method, URI, version or reason contains a space, CR or LF where the start line can't hold it.
    case invalidStartLine(String)
    /// A header name or value contains a CR or LF, or the name a colon.
    case invalidHeader(RTSPHeader)
}

/// The RTSP text format (RFC 2326 §4–7), kept apart from the message models.
public enum RTSPCodec {
    /// Decodes exactly one message (head and body). Use ``framing`` to split a byte stream first.
    public static let decoder = Convert<[UInt8], RTSPMessage, RTSPDecodingError>(RTSPReader.message)

    /// Encodes a request, writing `Content-Length` when the body isn't empty.
    public static let requestEncoder = Convert<RTSPRequest, [UInt8], RTSPEncodingError>(RTSPWriter.request)

    /// Encodes a response, writing `Content-Length` when the body isn't empty.
    public static let responseEncoder = Convert<RTSPResponse, [UInt8], RTSPEncodingError>(RTSPWriter.response)

    /// Splits a byte stream into whole messages: the messages complete in `buffer`, and the bytes
    /// of an incomplete one left over for the next chunk.
    public static let framing = Convert<[UInt8], (messages: [[UInt8]], rest: [UInt8]), RTSPDecodingError>(RTSPReader.frames)
}

enum RTSPReader {
    static let headEnd: [UInt8] = [13, 10, 13, 10]

    /// Where the head's blank line ends, if it has arrived.
    static func headLength(_ bytes: ArraySlice<UInt8>) -> Int? {
        bytes.count < headEnd.count
            ? nil
            : (bytes.startIndex ... bytes.endIndex - headEnd.count)
            .first { bytes[$0 ..< $0 + headEnd.count].elementsEqual(headEnd) }
            .map { $0 - bytes.startIndex + headEnd.count }
    }

    static func frames(_ buffer: [UInt8]) -> Result<(messages: [[UInt8]], rest: [UInt8]), RTSPDecodingError> {
        var messages: [[UInt8]] = []
        var rest = buffer[...]
        while let size = headLength(rest) {
            switch head(rest.prefix(size)).flatMap(contentLength) {
            case let .failure(error):
                return .failure(error)
            case let .success(length) where rest.count >= size + length:
                messages.append(Array(rest.prefix(size + length)))
                rest = rest.dropFirst(size + length)
            case .success:
                return .success((messages, Array(rest)))
            }
        }
        return .success((messages, Array(rest)))
    }

    struct Head: Sendable {
        let startLine: String
        let headers: RTSPHeaders
    }

    static func head(_ bytes: ArraySlice<UInt8>) -> Result<Head, RTSPDecodingError> {
        guard let text = String(bytes: bytes.dropLast(headEnd.count), encoding: .utf8) else { return .failure(.invalidText) }
        let lines = text.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline).map(String.init)
        return lines.dropFirst()
            .reduce(Result<[RTSPHeader], RTSPDecodingError>.success([])) { result, line in
                result.flatMap { headers in header(line).map { headers + [$0] } }
            }
            .map { Head(startLine: lines.first ?? "", headers: RTSPHeaders($0)) }
    }

    static func header(_ line: String) -> Result<RTSPHeader, RTSPDecodingError> {
        let parts = line.split(separator: ":", maxSplits: 1, omittingEmptySubsequences: false)
        guard parts.count == 2, !parts[0].isEmpty else { return .failure(.malformedHeader(line)) }
        return .success(RTSPHeader(name: String(parts[0]), value: parts[1].trimmingSpaces))
    }

    static func contentLength(_ head: Head) -> Result<Int, RTSPDecodingError> {
        guard let value = head.headers["Content-Length"] else { return .success(0) }
        return Int(value).flatMap { $0 >= 0 ? $0 : nil }.map(Result.success) ?? .failure(.invalidContentLength(value))
    }

    static func message(_ bytes: [UInt8]) -> Result<RTSPMessage, RTSPDecodingError> {
        guard let length = headLength(bytes[...]) else { return .failure(.malformedStartLine("")) }
        return head(bytes.prefix(length)).flatMap { head in
            contentLength(head).flatMap { expected in
                let body = Array(bytes.dropFirst(length))
                return body.count == expected
                    ? startLine(head.startLine, headers: head.headers.removing("Content-Length"), body: body)
                    : .failure(.lengthMismatch(expected: expected, available: body.count))
            }
        }
    }

    static func startLine(_ line: String, headers: RTSPHeaders, body: [UInt8]) -> Result<RTSPMessage, RTSPDecodingError> {
        let parts = line.split(separator: " ", maxSplits: 2, omittingEmptySubsequences: false).map(String.init)
        guard parts.count == 3, parts.allSatisfy({ !$0.isEmpty || $0 == parts[2] }) else { return .failure(.malformedStartLine(line)) }
        if parts[0].hasPrefix("RTSP/") || parts[0].hasPrefix("HTTP/") {
            return Int(parts[1]).filter { (100...999).contains($0) }
                .map { code in
                    .success(.response(RTSPResponse(version: parts[0], statusCode: code, reason: parts[2], headers: headers, body: body)))
                }
                ?? .failure(.malformedStartLine(line))
        }
        guard !parts[0].isEmpty, !parts[1].isEmpty, !parts[2].contains(" ") else { return .failure(.malformedStartLine(line)) }
        let method = RTSPMethod(rawValue: parts[0])
        return .success(.request(RTSPRequest(method: method, uri: parts[1], version: parts[2], headers: headers, body: body)))
    }
}

enum RTSPWriter {
    static func request(_ request: RTSPRequest) -> Result<[UInt8], RTSPEncodingError> {
        let tokens = [request.method.rawValue, request.uri, request.version]
        guard tokens.allSatisfy(isToken) else { return .failure(.invalidStartLine(tokens.joined(separator: " "))) }
        return message(start: tokens.joined(separator: " "), headers: request.headers, body: request.body)
    }

    static func response(_ response: RTSPResponse) -> Result<[UInt8], RTSPEncodingError> {
        let start = "\(response.version) \(response.statusCode) \(response.reason)"
        guard isToken(response.version), (100...999).contains(response.statusCode), !response.reason.contains(where: \.isNewline) else {
            return .failure(.invalidStartLine(start))
        }
        return message(start: start, headers: response.headers, body: response.body)
    }

    static func message(start: String, headers: RTSPHeaders, body: [UInt8]) -> Result<[UInt8], RTSPEncodingError> {
        let length = body.isEmpty ? [] : [RTSPHeader(name: "Content-Length", value: String(body.count))]
        let fields = headers.removing("Content-Length").fields + length
        return fields.first { !valid($0) }.map { .failure(.invalidHeader($0)) }
            ?? .success(Array(([start] + fields.map { "\($0.name): \($0.value)" }).map { $0 + "\r\n" }.joined().utf8) + [13, 10] + body)
    }

    static func isToken(_ text: String) -> Bool {
        !text.isEmpty && !text.contains { $0 == " " || $0.isNewline }
    }

    static func valid(_ header: RTSPHeader) -> Bool {
        !header.name.isEmpty
            && !header.name.contains { $0 == ":" || $0 == " " || $0.isNewline }
            && !header.value.contains(where: \.isNewline)
    }
}

extension Substring {
    var trimmingSpaces: String {
        String(drop { $0 == " " || $0 == "\t" }.reversed().drop { $0 == " " || $0 == "\t" }.reversed())
    }
}
