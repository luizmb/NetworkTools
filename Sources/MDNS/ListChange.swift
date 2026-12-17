// SPDX-License-Identifier: Apache-2.0

/// How one element of a keyed list changed between two snapshots.
public enum ListChange<A: Sendable>: Sendable {
    case added(A)
    case removed(A)
    case changed(from: A, to: A)
}

extension ListChange: Equatable where A: Equatable {}

public extension ListChange where A: Equatable {
    /// The changes that turn `old` into `new`, matching elements by `id`: removals first (in `old`
    /// order), then additions and changes (in `new` order). Equal elements produce nothing.
    /// - Parameters:
    ///   - old: The previous snapshot.
    ///   - new: The current snapshot.
    ///   - id: The identity of an element.
    /// - Returns: The changes.
    static func changes<ID: Hashable>(from old: [A], to new: [A], id: (A) -> ID) -> [ListChange<A>] {
        let before = Dictionary(old.map { (id($0), $0) }, uniquingKeysWith: { first, _ in first })
        let after = Set(new.map(id))
        let removed = old.filter { !after.contains(id($0)) }.map(ListChange.removed)
        let addedOrChanged = new.compactMap { element -> ListChange? in
            switch before[id(element)] {
            case .none: .added(element)
            case let .some(previous) where previous != element: .changed(from: previous, to: element)
            case .some: nil
            }
        }
        return removed + addedOrChanged
    }
}
