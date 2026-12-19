// SPDX-License-Identifier: Apache-2.0

import ReactiveConcurrency

extension Publisher {
    /// Emits values up to and including the first one `isLast` holds for, then finishes, which
    /// cancels the upstream. `prefix(while:)` instead needs one more value to see the end.
    func prefix(through isLast: @escaping @Sendable (Output) -> Bool) -> Publisher<Output, Failure> {
        flatMap(maxPublishers: 1) { value in
            Publisher<Output?, Never>.sequence(isLast(value) ? [value, nil] : [value]).setFailureType(to: Failure.self)
        }
        .prefix(while: { $0 != nil })
        .compactMap { $0 }
    }
}

/// A listener event, and whether it ends the stream (the service was withdrawn on request).
struct ListenStep: Sendable {
    let event: BonjourListenEvent
    let isLast: Bool
}
