// SPDX-License-Identifier: Apache-2.0

import FP

// MARK: - Convert as an arrow (the Kleisli category of Result)

public extension Convert {
    /// Runs this conversion, then `next` on its output: arrow composition in the Kleisli category
    /// of `Result`. The first failure wins.
    /// - Parameter next: The conversion of this one's output.
    /// - Returns: A conversion from this one's input to `next`'s output.
    func andThen<Next>(_ next: Convert<Output, Next, Failure>) -> Convert<Input, Next, Failure> {
        Convert<Input, Next, Failure> { input in run(input).flatMap(next.run) }
    }
}

// (>>>) :: Convert<a, b> -> Convert<b, c> -> Convert<a, c>
public func >>> <A, B, C, Failure>(
    _ first: Convert<A, B, Failure>,
    _ second: Convert<B, C, Failure>
) -> Convert<A, C, Failure> {
    first.andThen(second)
}

// (<<<) :: Convert<b, c> -> Convert<a, b> -> Convert<a, c>
public func <<< <A, B, C, Failure>(
    _ second: Convert<B, C, Failure>,
    _ first: Convert<A, B, Failure>
) -> Convert<A, C, Failure> {
    first.andThen(second)
}
