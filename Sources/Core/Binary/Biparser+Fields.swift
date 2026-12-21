// SPDX-License-Identifier: Apache-2.0

import FP

// Records in a monadic biparser (Xia, Orchard and Wang, "Composing bidirectional programs
// monadically"): each field is a codec that prints its part of the whole (`at`), and the fields are
// combined applicatively into the whole, the way a parser builds a struct with `pure(curry(T.init))`.
//
// ```swift
// let identity: BinaryCodec<PTPPortIdentity> = Biparser.pure(curry(PTPPortIdentity.init))
//     .apply(BinaryCodec<UInt64>.integer(.big).at(\.clockIdentity))
//     .apply(BinaryCodec<UInt16>.integer(.big).at(\.portNumber))
// ```

public extension Biparser where U == V {
    /// This codec as one field of a larger value: printing prints the field `keyPath` of the whole;
    /// parsing is unchanged.
    /// - Parameter keyPath: Where the field is in the whole.
    /// - Returns: A biparser that prints from the whole and produces the field.
    func at<Whole: Sendable>(_ keyPath: any KeyPath<Whole, V> & Sendable) -> Biparser<Input, E, Whole, V> {
        comap { .success($0[keyPath: keyPath]) }
    }
}

public extension Biparser {
    /// Applies the function this biparser produces to what `argument` produces, both directions in
    /// order (`<*>`).
    /// - Parameter argument: The next field.
    /// - Returns: A biparser producing the function's result.
    func apply<A: Sendable, B: Sendable>(_ argument: Biparser<Input, E, U, A>) -> Biparser<Input, E, U, B>
    where V == @Sendable (A) -> B {
        flatMap { function in argument.map(function) }
    }
}
