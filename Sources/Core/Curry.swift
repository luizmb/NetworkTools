// SPDX-License-Identifier: Apache-2.0

// Curried forms of 3- to 7-argument functions, for applicative building into memberwise
// initialisers: `Parser.pure(curry(T.init)) <*> a <*> b <*> c`. FP's `curry` covers two
// arguments; these overloads differ by arity.

/// Curries a 3-argument function.
/// - Parameter function: The function.
/// - Returns: One argument at a time.
public func curry<A: Sendable, B: Sendable, C, R>(
    _ function: @escaping @Sendable (A, B, C) -> R
) -> @Sendable (A) -> @Sendable (B) -> @Sendable (C) -> R {
    { a in { b in { c in function(a, b, c) } } }
}

/// Curries a 4-argument function.
/// - Parameter function: The function.
/// - Returns: One argument at a time.
public func curry<A: Sendable, B: Sendable, C: Sendable, D, R>(
    _ function: @escaping @Sendable (A, B, C, D) -> R
) -> @Sendable (A) -> @Sendable (B) -> @Sendable (C) -> @Sendable (D) -> R {
    { a in { b in { c in { d in function(a, b, c, d) } } } }
}

/// Curries a 5-argument function.
/// - Parameter function: The function.
/// - Returns: One argument at a time.
public func curry<A: Sendable, B: Sendable, C: Sendable, D: Sendable, E, R>(
    _ function: @escaping @Sendable (A, B, C, D, E) -> R
) -> @Sendable (A) -> @Sendable (B) -> @Sendable (C) -> @Sendable (D) -> @Sendable (E) -> R {
    { a in { b in { c in { d in { e in function(a, b, c, d, e) } } } } }
}

/// Curries a 6-argument function.
/// - Parameter function: The function.
/// - Returns: One argument at a time.
public func curry<A: Sendable, B: Sendable, C: Sendable, D: Sendable, E: Sendable, F, R>(
    _ function: @escaping @Sendable (A, B, C, D, E, F) -> R
) -> @Sendable (A) -> @Sendable (B) -> @Sendable (C) -> @Sendable (D) -> @Sendable (E) -> @Sendable (F) -> R {
    { a in { b in { c in { d in { e in { f in function(a, b, c, d, e, f) } } } } } }
}

/// Curries a 7-argument function.
/// - Parameter function: The function.
/// - Returns: One argument at a time.
public func curry<A: Sendable, B: Sendable, C: Sendable, D: Sendable, E: Sendable, F: Sendable, G, R>(
    _ function: @escaping @Sendable (A, B, C, D, E, F, G) -> R
) -> @Sendable (A) -> @Sendable (B) -> @Sendable (C) -> @Sendable (D) -> @Sendable (E) -> @Sendable (F) -> @Sendable (G) -> R {
    { a in { b in { c in { d in { e in { f in { g in function(a, b, c, d, e, f, g) } } } } } } }
}
