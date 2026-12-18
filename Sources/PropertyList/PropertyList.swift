// SPDX-License-Identifier: Apache-2.0

import FP
import FPMacros

/// A property list value: the data model of Apple's plist formats, typed and `Sendable` (unlike
/// Foundation's `Any`-based `PropertyListSerialization`).
@Prisms([.prisms])
public indirect enum PropertyList: Sendable, Hashable {
    /// `true` or `false`.
    case boolean(Bool)
    /// A signed integer. (Binary plists can also hold unsigned integers above `Int64.max`; those
    /// are rejected.)
    case integer(Int64)
    /// A floating-point number. Single-precision values are widened.
    case real(Double)
    /// A moment, as seconds since 2001-01-01 00:00:00 UTC (Foundation's reference date).
    case date(secondsSinceReferenceDate: Double)
    /// Raw bytes.
    case data([UInt8])
    /// Text.
    case string(String)
    /// A keyed-archive object reference (`NSKeyedArchiver`'s `CF$UID`).
    case uid(UInt64)
    /// An ordered list.
    case array([PropertyList])
    /// String-keyed values.
    case dictionary([String: PropertyList])
}

public extension PropertyList {
    /// The value at `key` when this is a dictionary.
    subscript(key: String) -> PropertyList? {
        PropertyList.prism.dictionary.preview(self)?[key]
    }
}
