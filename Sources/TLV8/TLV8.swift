// SPDX-License-Identifier: Apache-2.0

import Core
import FP
import FPMacros

/// One TLV8 item: a type byte and its value (HomeKit Accessory Protocol §14.1, used by AirPlay 2
/// pairing). On the wire a value longer than 255 bytes is split into fragments of the same type;
/// here it is always whole.
@Lenses(init: .public)
public struct TLV8Item: Sendable, Hashable {
    /// The item's type.
    public let type: UInt8
    /// The item's whole value, of any length.
    public let value: [UInt8]
}

public extension TLV8Item {
    /// The empty item of type `0xFF` that separates two consecutive items of the same type, which
    /// would otherwise read as one fragmented value when the first is a multiple of 255 bytes long.
    static let separator = TLV8Item(type: 0xFF, value: [])
}

public extension [TLV8Item] {
    /// The first item of `type`, if there is one.
    /// - Parameter type: The type to look for.
    /// - Returns: The item.
    func first(ofType type: UInt8) -> TLV8Item? {
        first { $0.type == type }
    }
}

/// Why bytes are not TLV8, or items can't be written as TLV8.
@Prisms([.prisms])
public enum TLV8Error: Error, Sendable, Equatable {
    /// A fragment's header or value ran past the end, or a fragment couldn't be written.
    case malformed(ParseError<Int>)
}

/// The TLV8 wire format, kept apart from the ``TLV8Item`` model.
public enum TLV8Codec {
    /// The format in both directions, from one description: fragments of a type byte and a
    /// length-prefixed value, joined into whole items when parsing and split when printing.
    public static let codec: BinaryCodec<[TLV8Item]> = TLV8Wire.fragment.many().map(TLV8Wire.joining, expecting: "TLV8 items")

    /// Decodes a whole TLV8 body. Consecutive fragments of one type are joined while each but the
    /// last is 255 bytes long, so a value of any length comes back whole.
    public static let decoder = Convert<[UInt8], [TLV8Item], TLV8Error> { bytes in
        codec.parseAll(bytes[...]).mapError(TLV8Error.malformed)
    }

    /// Encodes items, splitting each value into fragments of at most 255 bytes. Put a
    /// ``TLV8Item/separator`` between two items of the same type.
    public static let encoder = ByteEncoder<[TLV8Item], TLV8Error> { items in
        codec.print(items).map(Array.init).mapError(TLV8Error.malformed)
    }
}

/// TLV8 fragments: the wire's unit, at most 255 bytes of one item's value.
enum TLV8Wire {
    struct Fragment: Sendable {
        let type: UInt8
        let value: [UInt8]
    }

    static let maximumFragment = 255

    static let fragment: BinaryCodec<Fragment> = BinaryCodec<UInt8>.byte
        .zip(BinaryCodec<[UInt8]>.remaining.lengthPrefixed(by: BinaryCodec<UInt8>.byte))
        .map(
            PartialIso<(UInt8, [UInt8]), Fragment, Never>(
                apply: { .success(Fragment(type: $0.0, value: $0.1)) },
                unapply: { .success(($0.type, $0.value)) }
            ),
            expecting: "TLV8 fragment"
        )

    /// Fragments to whole items and back: printing splits each item; parsing joins each run of
    /// same-type fragments that continues past a full (255-byte) one.
    static let joining = PartialIso<[Fragment], [TLV8Item], Never>(
        apply: { .success(joined($0)) },
        unapply: { items in .success(items.flatMap { item in fragments(of: item.value).map { Fragment(type: item.type, value: $0) } }) }
    )

    static func joined(_ fragments: [Fragment]) -> [TLV8Item] {
        fragments.reduce(into: (items: [TLV8Item](), continues: false)) { state, fragment in
            if state.continues, let last = state.items.last, last.type == fragment.type {
                state.items[state.items.count - 1] = TLV8Item(type: last.type, value: last.value + fragment.value)
            } else {
                state.items.append(TLV8Item(type: fragment.type, value: fragment.value))
            }
            state.continues = fragment.value.count == maximumFragment
        }.items
    }

    /// The value's fragments: one empty fragment for an empty value.
    static func fragments(of value: [UInt8]) -> [[UInt8]] {
        value.isEmpty
            ? [[]]
            : stride(from: 0, to: value.count, by: maximumFragment).map { Array(value[$0 ..< min($0 + maximumFragment, value.count)]) }
    }
}
