// SPDX-License-Identifier: Apache-2.0

// Curried forms of 3-, 6- and 7-argument functions, for applicative parsing into memberwise
// initialisers (`pure(curry(T.init)) <*> a <*> b <*> c`). FP's `curry` covers two arguments.

func curry<A: Sendable, B: Sendable, C, R>(
    _ function: @escaping @Sendable (A, B, C) -> R
) -> @Sendable (A) -> @Sendable (B) -> @Sendable (C) -> R {
    { a in { b in { c in function(a, b, c) } } }
}

func curry<A: Sendable, B: Sendable, C: Sendable, D: Sendable, E: Sendable, F, R>(
    _ function: @escaping @Sendable (A, B, C, D, E, F) -> R
) -> @Sendable (A) -> @Sendable (B) -> @Sendable (C) -> @Sendable (D) -> @Sendable (E) -> @Sendable (F) -> R {
    { a in { b in { c in { d in { e in { f in function(a, b, c, d, e, f) } } } } } }
}

func curry<A: Sendable, B: Sendable, C: Sendable, D: Sendable, E: Sendable, F: Sendable, G, R>(
    _ function: @escaping @Sendable (A, B, C, D, E, F, G) -> R
) -> @Sendable (A) -> @Sendable (B) -> @Sendable (C) -> @Sendable (D) -> @Sendable (E) -> @Sendable (F) -> @Sendable (G) -> R {
    { a in { b in { c in { d in { e in { f in { g in function(a, b, c, d, e, f, g) } } } } } } }
}
