// SPDX-License-Identifier: Apache-2.0

import Core
import FP
import PTPIP

/// Sony's own payloads.
public enum SonyCodec {
    /// The JPEG inside a live-view frame (`GetObject` of ``sonyLiveViewObjectHandle``). Sony's header
    /// starts with the JPEG's offset and size as little-endian `UInt32`s; a frame whose header doesn't
    /// fit falls back to the bytes from the first start-of-image marker (`FF D8`) on.
    public static let liveViewJPEG = Convert<[UInt8], [UInt8], SonyCameraError> { frame in
        located(frame) ?? scanned(frame) ?? .failure(.noLiveViewImage)
    }

    /// Every property, from ``SonyOperations/allProperties``: a 64-bit count, then each property's
    /// code, type, access, default and current values, and the values it allows.
    public static let properties = Convert<[UInt8], [SonyPropertyInfo], SonyCameraError> { bytes in
        SonyPropertyWire.all.parseAll(bytes).mapError { .decoding(.binary($0)) }
    }

    /// The live-view status property's value: 2 streams, 1 stops (16-bit, little-endian).
    @available(*, deprecated, message: "Live view needs no switching on: read GetObject of sonyLiveViewObjectHandle")
    public static func liveViewStatus(_ enabled: Bool) -> [UInt8] {
        [enabled ? 2 : 1, 0]
    }

    static func located(_ frame: [UInt8]) -> Result<[UInt8], SonyCameraError>? {
        guard frame.count >= 8 else { return nil }
        let offset = Int(littleEndianBytes: frame[0 ..< 4])
        let size = Int(littleEndianBytes: frame[4 ..< 8])
        return offset >= 8 && size > 0 && offset + size <= frame.count ? .success(Array(frame[offset ..< offset + size])) : nil
    }

    static func scanned(_ frame: [UInt8]) -> Result<[UInt8], SonyCameraError>? {
        zip(frame.indices, frame.indices.dropFirst())
            .first { frame[$0.0] == 0xFF && frame[$0.1] == 0xD8 }
            .map { .success(Array(frame[$0.0...])) }
    }
}

/// One property as the camera describes it. Values stay little-endian bytes in the property's own
/// type; ``currentValue`` reads the integer types.
public struct SonyPropertyInfo: Sendable, Hashable {
    /// The values the property allows.
    public enum Form: Sendable, Hashable {
        case none
        case range(minimum: [UInt8], maximum: [UInt8], step: [UInt8])
        case enumeration([[UInt8]])
    }

    public var property: SonyDeviceProperty
    /// The PTP data type: 1–8 the integers from 8 to 64 bits (odd signed, even unsigned), 0xFFFF a string.
    public var dataType: UInt16
    /// Whether the computer can set it now. With the camera's dials in charge, or with no lens
    /// attached, aperture and shutter speed are read-only.
    public var writable: Bool
    public var enabled: Bool
    public var defaultValue: [UInt8]
    public var current: [UInt8]
    public var form: Form

    public init(
        property: SonyDeviceProperty,
        dataType: UInt16,
        writable: Bool,
        enabled: Bool,
        defaultValue: [UInt8],
        current: [UInt8],
        form: Form
    ) {
        self.property = property
        self.dataType = dataType
        self.writable = writable
        self.enabled = enabled
        self.defaultValue = defaultValue
        self.current = current
        self.form = form
    }

    /// The current value as an unsigned integer, for the integer types.
    public var currentValue: UInt64? {
        dataType <= 8 ? current.reversed().reduce(UInt64(0)) { $0 << 8 | UInt64($1) } : nil
    }
}

enum SonyPropertyWire {
    static let u8: BinaryParser<UInt8> = .byte
    static let u16: BinaryParser<UInt16> = .integer(.little)
    static let u64: BinaryParser<UInt64> = .integer(.little)

    /// The fewest bytes one property takes: code, type, access, enabled, two one-byte values, the form flag.
    static let smallestProperty = 9

    static let all: BinaryParser<[SonyPropertyInfo]> = u64 >>- { count in counted(count, atLeast: smallestProperty, property) }

    /// `count` elements of at least `bytesEach` bytes each. A count the remaining input can't hold fails
    /// before anything is built, so a corrupt or hostile count can neither trap nor exhaust memory.
    static func counted<A: Sendable>(_ count: UInt64, atLeast bytesEach: Int, _ element: BinaryParser<A>) -> BinaryParser<[A]> {
        BinaryParser<Int>.remaining >>- { remaining in
            count <= UInt64(remaining / bytesEach)
                ? ByteParsers.count(Int(count), element)
                : BinaryParser<Int>.offset >>- { offset in
                    .fail(.unexpectedEnd(needed: needed(count, bytesEach), offset: offset))
                }
        }
    }

    static func needed(_ count: UInt64, _ bytesEach: Int) -> Int {
        let product = Int(clamping: count).multipliedReportingOverflow(by: bytesEach)
        return product.overflow ? Int.max : product.partialValue
    }

    /// The fewest bytes one value of a type takes; a string is at least its one-byte count.
    static func width(_ type: UInt16) -> Int {
        switch type {
        case 3 ... 4: 2
        case 5 ... 6: 4
        case 7 ... 8: 8
        default: 1
        }
    }

    static let property: BinaryParser<SonyPropertyInfo> = u16 >>- { code in
        u16 >>- { type in
            BinaryParser.pure(curry(info(code: code, type: type)))
                <*> u8
                <*> u8
                <*> value(type)
                <*> value(type)
                <*> form(type)
        }
    }

    static func info(code: UInt16, type: UInt16) -> @Sendable (UInt8, UInt8, [UInt8], [UInt8], SonyPropertyInfo.Form) -> SonyPropertyInfo {
        { access, enabled, defaultValue, current, form in
            SonyPropertyInfo(
                property: SonyDeviceProperty(rawValue: code),
                dataType: type,
                writable: access != 0,
                enabled: enabled != 0,
                defaultValue: defaultValue,
                current: current,
                form: form
            )
        }
    }

    /// One value of a PTP data type: an integer of its width, or a string (a count of UTF-16 units
    /// first, kept with the units).
    static func value(_ type: UInt16) -> BinaryParser<[UInt8]> {
        switch type {
        case 1 ... 2: .bytes(count: 1)
        case 3 ... 4: .bytes(count: 2)
        case 5 ... 6: .bytes(count: 4)
        case 7 ... 8: .bytes(count: 8)
        case 0xFFFF: u8 >>- { units in BinaryParser<[UInt8]>.bytes(count: 2 * Int(units)).map { [units] + $0 } }
        default: BinaryParser<Int>.offset >>- { BinaryParser<[UInt8]>.fail(.malformedVariableLength(offset: $0)) }
        }
    }

    /// 1 a range (minimum, maximum, step); 2 an enumeration (a 16-bit count, then the values).
    static func form(_ type: UInt16) -> BinaryParser<SonyPropertyInfo.Form> {
        u8 >>- { flag in
            switch flag {
            case 1: BinaryParser.pure(curry(range)) <*> value(type) <*> value(type) <*> value(type)
            case 2: u16 >>- { count in counted(UInt64(count), atLeast: width(type), value(type)).map(SonyPropertyInfo.Form.enumeration) }
            default: .pure(SonyPropertyInfo.Form.none)
            }
        }
    }

    @Sendable static func range(_ minimum: [UInt8], _ maximum: [UInt8], _ step: [UInt8]) -> SonyPropertyInfo.Form {
        .range(minimum: minimum, maximum: maximum, step: step)
    }
}

extension Int {
    /// A little-endian unsigned integer from its bytes.
    init(littleEndianBytes bytes: ArraySlice<UInt8>) {
        self = bytes.reversed().reduce(0) { $0 << 8 | Int($1) }
    }
}
