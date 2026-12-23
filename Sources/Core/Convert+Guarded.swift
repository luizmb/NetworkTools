// SPDX-License-Identifier: Apache-2.0

import FP

public extension ReaderTResult where Env: Sendable, A: Sendable {
    /// Fails with `check`'s error before running the conversion, when it has one: a validation in
    /// front of an encoder.
    /// - Parameter check: The error for an input the conversion must refuse, or `nil` to go on.
    /// - Returns: The guarded conversion.
    func guarded(_ check: @escaping @Sendable (Env) -> E?) -> ReaderTResult {
        ReaderTResult { input in check(input).map(Result.failure) ?? run(input) }
    }
}
