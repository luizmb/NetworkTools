// SPDX-License-Identifier: Apache-2.0

import FP

// MARK: - Convert as an arrow (the Kleisli category of Result)

// FP 4's `Convert` (an alias of `ReaderTResult`) has no end-to-end composition yet; these stay here
// until it does.

public extension ReaderTResult where Env: Sendable, A: Sendable, E: Sendable {
    /// Runs this conversion, then `next` on its output: arrow composition in the Kleisli category
    /// of `Result`. The first failure wins.
    /// - Parameter next: The conversion of this one's output.
    /// - Returns: A conversion from this one's input to `next`'s output.
    func andThen<Next: Sendable>(_ next: Convert<A, Next, E>) -> Convert<Env, Next, E> {
        Convert<Env, Next, E> { input in run(input).flatMap(next.run) }
    }
}

// (>>>) :: Convert<a, b> -> Convert<b, c> -> Convert<a, c>
public func >>> <A: Sendable, B: Sendable, C: Sendable, Failure: Error>(
    _ first: Convert<A, B, Failure>,
    _ second: Convert<B, C, Failure>
) -> Convert<A, C, Failure> {
    first.andThen(second)
}

// (<<<) :: Convert<b, c> -> Convert<a, b> -> Convert<a, c>
public func <<< <A: Sendable, B: Sendable, C: Sendable, Failure: Error>(
    _ second: Convert<B, C, Failure>,
    _ first: Convert<A, B, Failure>
) -> Convert<A, C, Failure> {
    first.andThen(second)
}

public extension ReaderTResult where Env: Sendable, A: Sendable {
    /// Fails with `check`'s error before running the conversion, when it has one: a validation in
    /// front of an encoder.
    /// - Parameter check: The error for an input the conversion must refuse, or `nil` to go on.
    /// - Returns: The guarded conversion.
    func guarded(_ check: @escaping @Sendable (Env) -> E?) -> ReaderTResult {
        ReaderTResult { input in check(input).map(Result.failure) ?? run(input) }
    }
}
