// SPDX-License-Identifier: Apache-2.0

import FP
import FPMacros

/// An SDP session description (RFC 4566): who offers the session, and its media.
///
/// Besides the lines every description has (`v=`, `o=`, `s=`), the session and each media section
/// keep their other lines in order as ``SDPField``s, unknown types included, so a description
/// decodes and encodes back to the same lines.
@Lenses(init: .public)
public struct SessionDescription: Sendable, Hashable {
    /// The protocol version (`v=`), always 0.
    public let version: Int
    /// The session's originator and identifier (`o=`).
    public let origin: SDPOrigin
    /// The session name (`s=`).
    public let name: String
    /// The session-level lines after `s=`, in order.
    public let fields: [SDPField]
    /// The media sections (`m=` and the lines under each), in order.
    public let media: [SDPMedia]
}

/// The session's originator and identifier (`o=<username> <sess-id> <sess-version> <nettype>
/// <addrtype> <unicast-address>`).
@Lenses(init: .public)
public struct SDPOrigin: Sendable, Hashable {
    /// The user's login, or `-`.
    public let username: String
    /// The session's numeric identifier.
    public let sessionID: String
    /// The version of this description of the session.
    public let sessionVersion: String
    /// The network type, `IN` for the internet.
    public let networkType: String
    /// The address type, `IP4` or `IP6`.
    public let addressType: String
    /// The address of the machine that created the session.
    public let address: String
}

/// One media section: its `m=` line and the lines under it.
@Lenses(init: .public)
public struct SDPMedia: Sendable, Hashable {
    /// The media type: `audio`, `video`, `text`, `application` or `message`.
    public let media: String
    /// The transport port.
    public let port: UInt16
    /// How many consecutive ports, when given (`<port>/<number of ports>`).
    public let portCount: Int?
    /// The transport protocol, e.g. `RTP/AVP`.
    public let transport: String
    /// The media formats, e.g. RTP payload type numbers.
    public let formats: [String]
    /// The lines under `m=`, in order.
    public let fields: [SDPField]
}

/// A line of a session or media section, other than `v=`, `o=`, `s=` and `m=`.
@Prisms([.prisms])
public enum SDPField: Sendable, Hashable {
    /// `i=`: a description.
    case information(String)
    /// `u=`: a URI with more information.
    case uri(String)
    /// `e=`: an email address.
    case email(String)
    /// `p=`: a phone number.
    case phone(String)
    /// `c=`: connection data.
    case connection(SDPConnection)
    /// `b=`: a bandwidth limit.
    case bandwidth(SDPBandwidth)
    /// `t=`: when the session is active.
    case timing(SDPTiming)
    /// `r=`: repeat times, as written.
    case repeatTimes(String)
    /// `z=`: time-zone adjustments, as written.
    case zones(String)
    /// `k=`: an encryption key, as written.
    case key(String)
    /// `a=`: an attribute.
    case attribute(SDPAttribute)
    /// A line of a type this model doesn't know, kept as written.
    case other(type: Character, value: String)
}

/// Connection data (`c=<nettype> <addrtype> <connection-address>`).
@Lenses(init: .public)
public struct SDPConnection: Sendable, Hashable {
    /// The network type, `IN` for the internet.
    public let networkType: String
    /// The address type, `IP4` or `IP6`.
    public let addressType: String
    /// The address, with a TTL and count suffix for multicast (`224.2.1.1/127`).
    public let address: String
}

/// A bandwidth limit (`b=<bwtype>:<bandwidth>`).
@Lenses(init: .public)
public struct SDPBandwidth: Sendable, Hashable {
    /// The modifier, e.g. `AS` or `CT`.
    public let type: String
    /// The limit, in kilobits per second for `AS` and `CT`.
    public let value: UInt64
}

/// When a session is active (`t=<start-time> <stop-time>`), as NTP seconds; `0 0` is unbounded.
@Lenses(init: .public)
public struct SDPTiming: Sendable, Hashable {
    /// The start time.
    public let start: UInt64
    /// The stop time.
    public let stop: UInt64
}

/// An attribute: `a=<name>` for a flag, or `a=<name>:<value>`.
@Lenses(init: .public)
public struct SDPAttribute: Sendable, Hashable {
    /// The attribute's name, e.g. `rtpmap`.
    public let name: String
    /// Its value, `nil` for a flag such as `recvonly`.
    public let value: String?
}

public extension SessionDescription {
    /// The session-level attributes, in order.
    var attributes: [SDPAttribute] { fields.compactMap(SDPField.prism.attribute.preview) }
    /// The session-level connection data, if any.
    var connection: SDPConnection? { fields.lazy.compactMap(SDPField.prism.connection.preview).first }
}

public extension SDPMedia {
    /// The section's attributes, in order.
    var attributes: [SDPAttribute] { fields.compactMap(SDPField.prism.attribute.preview) }
    /// The section's own connection data, if any (otherwise the session's applies).
    var connection: SDPConnection? { fields.lazy.compactMap(SDPField.prism.connection.preview).first }
}

public extension [SDPAttribute] {
    /// The value of the first attribute called `name`: `.some(nil)` for a flag, `nil` when absent.
    /// - Parameter name: The attribute's name.
    /// - Returns: Its value.
    func value(of name: String) -> String?? {
        first { $0.name == name }.map(\.value)
    }
}
