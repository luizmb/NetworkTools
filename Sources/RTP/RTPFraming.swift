// SPDX-License-Identifier: Apache-2.0

import Core
import FP
import FPMacros

/// How RTP packets are delimited on a stream transport such as TCP: each one follows a 16-bit
/// big-endian length (RFC 4571). The framing is separate from the packet codec, so a frame is
/// just bytes; decode it with ``RTPPacket/decode(_:)`` when it is a plain RTP packet.
public struct RTPFraming: Sendable, Hashable {
    /// Whether the length counts its own two octets.
    public let lengthIncludesPrefix: Bool

    /// Creates a framing.
    /// - Parameter lengthIncludesPrefix: Whether the length counts its own two octets.
    public init(lengthIncludesPrefix: Bool) {
        self.lengthIncludesPrefix = lengthIncludesPrefix
    }
}

public extension RTPFraming {
    /// RFC 4571: the length counts the packet only.
    static let rfc4571 = RTPFraming(lengthIncludesPrefix: false)

    /// The length counts its own two octets too. AirPlay 2's buffered audio stream uses this
    /// (shairport-sync, `ap2_buffered_audio_processor.c`, which subtracts 2 from each length).
    static let inclusiveLength = RTPFraming(lengthIncludesPrefix: true)

    /// The longest frame the 16-bit length can describe.
    var maximumFrameLength: Int { Int(UInt16.max) - overhead }

    /// What the length adds to a frame's size.
    private var overhead: Int { lengthIncludesPrefix ? 2 : 0 }
}

/// Why bytes could not be framed or unframed.
@Prisms([.prisms])
public enum RTPFramingError: Error, Sendable, Hashable {
    /// A byte-level failure.
    case binary(BinaryParseError)
    /// A frame is longer than the length field can describe.
    case frameTooLarge(Int, maximum: Int)
    /// An inclusive length below 2, which can't count its own octets.
    case invalidLength(UInt16)
}

public extension RTPFraming {
    /// One frame: its length, then its bytes.
    var encoder: ByteEncoder<[UInt8], RTPFramingError> {
        ByteEncoders.prefixed(by: length, .raw)
    }

    /// One frame's bytes. Fails with `.binary(.unexpectedEnd)` while the frame is incomplete.
    var parser: ByteParser<[UInt8], RTPFramingError> {
        let errors = RTPFramingError.prism.binary
        let overhead = overhead
        let length = BinaryParser<UInt16>
            .integer(.big)
            .embed(errors)
            .ensure({ Int($0) >= overhead }, else: RTPFramingError.invalidLength)
        return length >>- { length in BinaryParser<[UInt8]>.bytes(count: Int(length) - overhead).embed(errors) }
    }

    /// Feeds bytes from the stream and takes out every frame they complete; an incomplete frame
    /// stays in the buffer for the next chunk.
    /// - Parameter chunk: The bytes just read.
    /// - Returns: The complete frames, in order, as a step over the buffer. After a failure the
    ///   stream can't be resynchronised and should be closed.
    func feed(_ chunk: [UInt8]) -> Stateful<RTPFrameBuffer, Result<[[UInt8]], RTPFramingError>> {
        RTPFrameBuffer.lens.pending.zoom(Stateful { pending in
            switch frames(in: (pending + chunk)[...]) {
            case let .success(split):
                pending = Array(split.rest)
                return .success(split.frames)
            case let .failure(error):
                pending += chunk
                return .failure(error)
            }
        })
    }

    private var length: ByteEncoder<Int, RTPFramingError> {
        let maximum = maximumFrameLength
        let overhead = overhead
        return ByteEncoder<UInt16, RTPFramingError>.integer(.big)
            .contramap { UInt16(truncatingIfNeeded: $0 + overhead) }
            .guarded { $0 > maximum ? .frameTooLarge($0, maximum: maximum) : nil }
    }

    /// Every complete frame at the front of `input`, and what is left. A loop rather than
    /// recursion, so a chunk of many small frames can't exhaust the stack.
    private func frames(in input: ByteInput) -> Result<(frames: [[UInt8]], rest: ByteInput), RTPFramingError> {
        var frames: [[UInt8]] = []
        var rest = input
        while true {
            switch parser.parse(rest) {
            case let .success((frame, remaining)):
                frames.append(frame)
                rest = remaining
            case .failure(.binary(.unexpectedEnd)):
                return .success((frames: frames, rest: rest))
            case let .failure(error):
                return .failure(error)
            }
        }
    }
}

/// The bytes of a frame that has not fully arrived yet.
@Lenses(init: .public)
public struct RTPFrameBuffer: Sendable, Hashable {
    /// The bytes read but not yet framed.
    public var pending: [UInt8] = []
}
