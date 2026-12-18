// SPDX-License-Identifier: Apache-2.0

import FP
import FPMacros

/// One event of a Server-Sent Events stream (WHATWG HTML, §9.2 "Server-sent events").
@Lenses(init: .public)
public struct ServerSentEvent: Sendable, Hashable {
    /// The event type (`event:`); `nil` is the default type, `message`.
    public var event: String?
    /// The payload. Line breaks are written as several `data:` lines and read back as LF.
    public var data: String
    /// The event ID (`id:`) given in this event's block; `nil` when the block has none. A client
    /// keeps the last one it saw (see ``SSEDecoderState/lastEventID``).
    public var id: String?
}

/// What a Server-Sent Events stream carries: events, comments (often keep-alives) and the
/// reconnection time.
@Prisms([.prisms])
public enum SSEMessage: Sendable, Hashable {
    /// An event, dispatched at the blank line that ends its block.
    case event(ServerSentEvent)
    /// A comment line (`: text`), which clients ignore; servers send them to keep idle
    /// connections open.
    case comment(String)
    /// How long a client waits before reconnecting, in milliseconds (`retry:`).
    case retry(milliseconds: Int)
}
