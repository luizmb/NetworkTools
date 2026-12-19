// SPDX-License-Identifier: Apache-2.0

import Core
import Foundation
import FP
import FPMacros

/// Why bytes aren't a PTP/IP packet or dataset.
@Prisms([.prisms])
public enum PTPIPDecodingError: Error, Sendable, Hashable {
    /// The bytes ran out, or another binary-level failure.
    case binary(BinaryParseError)
    /// A packet's length field is shorter than its own 8-byte header.
    case invalidLength(UInt32)
}

/// A parser of PTP/IP wire values.
public typealias PTPIPParser<A> = ByteParser<A, PTPIPDecodingError>

/// The parsers behind ``PTPIPCodec``. Everything is little-endian.
public enum PTPIPWire {
    static let errors = PTPIPDecodingError.prism.binary
    static let uint8: PTPIPParser<UInt8> = BinaryParser<UInt8>.byte.embed(errors)
    static let uint16: PTPIPParser<UInt16> = BinaryParser<UInt16>.integer(.little).embed(errors)
    static let uint32: PTPIPParser<UInt32> = BinaryParser<UInt32>.integer(.little).embed(errors)
    static let uint64: PTPIPParser<UInt64> = BinaryParser<UInt64>.integer(.little).embed(errors)
    static let rest: PTPIPParser<[UInt8]> = BinaryParser<[UInt8]>.rest.embed(errors)
    static let operationCode: PTPIPParser<PTPIPOperationCode> = uint16.map(PTPIPOperationCode.init(rawValue:))
    static let responseCode: PTPIPParser<PTPIPResponseCode> = uint16.map(PTPIPResponseCode.init(rawValue:))
    static let eventCode: PTPIPParser<PTPIPEventCode> = uint16.map(PTPIPEventCode.init(rawValue:))
    static let objectFormat: PTPIPParser<PTPIPObjectFormat> = uint16.map(PTPIPObjectFormat.init(rawValue:))
    static let dataPhase: PTPIPParser<PTPIPDataPhase> = uint32.map(PTPIPDataPhase.init(rawValue:))
    static let parameters: PTPIPParser<[UInt32]> = ByteParsers.manyUntilEnd(uint32, errors: errors)

    /// 16 bytes, in RFC 4122 order.
    public static let guid: PTPIPParser<UUID> = BinaryParser<[UInt8]>.bytes(count: 16).embed(errors).map(PTPIPCodec.uuid)

    /// A NUL-terminated UTF-16LE string, as in the init packets.
    public static let terminatedString: PTPIPParser<String> = units.map { String(decoding: $0, as: UTF16.self) }

    static let units: PTPIPParser<[UInt16]> = uint16 >>- { unit in
        unit == 0 ? .pure([]) : units.map { [unit] + $0 }
    }

    /// A PTP dataset string: a count of UTF-16 units including the NUL, then the units (ISO 15740 §5.3).
    public static let string: PTPIPParser<String> = uint8 >>- { count in
        count == 0
            ? .pure("")
            : ByteParsers.count(Int(count), uint16).map { String(decoding: $0.prefix { $0 != 0 }, as: UTF16.self) }
    }

    /// A PTP array: a 32-bit count, then the elements (ISO 15740 §5.3).
    public static func array<A: Sendable>(_ element: PTPIPParser<A>) -> PTPIPParser<[A]> {
        uint32 >>- { ByteParsers.count(Int($0), element) }
    }

    static let identity: PTPIPParser<PTPIPIdentity> = PTPIPParser.pure(curry(PTPIPIdentity.init)) <*> guid <*> terminatedString

    static let request: PTPIPParser<PTPIPOperationRequest> = PTPIPParser.pure(curry(PTPIPOperationRequest.init))
        <*> dataPhase <*> operationCode <*> uint32 <*> parameters

    static let response: PTPIPParser<PTPIPOperationResponse> = PTPIPParser.pure(curry(PTPIPOperationResponse.init))
        <*> responseCode <*> uint32 <*> parameters

    static let event: PTPIPParser<PTPIPEvent> = PTPIPParser.pure(curry(PTPIPEvent.init)) <*> eventCode <*> uint32 <*> parameters

    /// A whole packet: length, type, then a payload of exactly `length - 8` bytes.
    public static let packet: PTPIPParser<PTPIPPacket> = uint32 >>- { length in
        length < 8
            ? .fail(.invalidLength(length))
            : uint32.map(PTPIPPacketType.init(rawValue:)) >>- { type in
                ByteParsers.isolate(Int(length) - 8, payload(type), errors: errors)
            }
    }

    /// A packet type's payload; a type this library doesn't know is kept as its bytes.
    static func payload(_ type: PTPIPPacketType) -> PTPIPParser<PTPIPPacket> {
        payloads[type] ?? rest.map { PTPIPPacket.other(type: type, payload: $0) }
    }

    static let payloads: [PTPIPPacketType: PTPIPParser<PTPIPPacket>] = [
        .initCommandRequest: PTPIPParser.pure(curry(PTPIPPacket.initCommandRequest)) <*> identity <*> uint32,
        .initCommandAck: PTPIPParser.pure(curry(PTPIPPacket.initCommandAck)) <*> uint32 <*> identity <*> uint32,
        .initEventRequest: uint32.map(PTPIPPacket.initEventRequest),
        .initEventAck: rest.map { _ in .initEventAck },
        .initFail: uint32.map(PTPIPPacket.initFail),
        .operationRequest: request.map(PTPIPPacket.operationRequest),
        .operationResponse: response.map(PTPIPPacket.operationResponse),
        .event: event.map(PTPIPPacket.event),
        .startData: PTPIPParser.pure(curry(PTPIPPacket.startData)) <*> uint32 <*> uint64,
        .data: PTPIPParser.pure(curry(PTPIPPacket.data)) <*> uint32 <*> rest,
        .cancel: uint32.map(PTPIPPacket.cancel),
        .endData: PTPIPParser.pure(curry(PTPIPPacket.endData)) <*> uint32 <*> rest,
        .probeRequest: rest.map { _ in .probeRequest },
        .probeResponse: rest.map { _ in .probeResponse },
    ]

    static let vendor: PTPIPParser<DeviceVendor> = PTPIPParser.pure(curry(DeviceVendor.init))
        <*> uint16 <*> uint32 <*> uint16 <*> string <*> uint16

    static let capabilities: PTPIPParser<DeviceCapabilities> = PTPIPParser.pure(curry(DeviceCapabilities.init))
        <*> array(operationCode) <*> array(eventCode) <*> array(uint16) <*> array(objectFormat) <*> array(objectFormat)

    static let product: PTPIPParser<DeviceProduct> = PTPIPParser.pure(curry(DeviceProduct.init))
        <*> string <*> string <*> string <*> string

    /// The `GetDeviceInfo` dataset.
    public static let deviceInfo: PTPIPParser<PTPIPDeviceInfo> =
        (PTPIPParser.pure(curry(DeviceInfoParts.init)) <*> vendor <*> capabilities <*> product).map(PTPIPCodec.deviceInfoParts.get)

    static let objectFile: PTPIPParser<ObjectFile> = PTPIPParser.pure(curry(ObjectFile.init))
        <*> uint32 <*> objectFormat <*> uint16 <*> uint32

    static let objectPixels: PTPIPParser<ObjectPixels> = PTPIPParser.pure(curry(ObjectPixels.init))
        <*> objectFormat <*> uint32 <*> uint32 <*> uint32 <*> uint32 <*> uint32 <*> uint32

    static let objectTree: PTPIPParser<ObjectTree> = PTPIPParser.pure(curry(ObjectTree.init))
        <*> uint32 <*> uint16 <*> uint32 <*> uint32

    static let objectNames: PTPIPParser<ObjectNames> = PTPIPParser.pure(curry(ObjectNames.init))
        <*> string <*> string <*> string <*> string

    /// The `GetObjectInfo` dataset.
    public static let objectInfo: PTPIPParser<PTPIPObjectInfo> =
        (PTPIPParser.pure(curry(ObjectInfoParts.init)) <*> objectFile <*> objectPixels <*> objectTree <*> objectNames)
        .map(PTPIPCodec.objectInfoParts.get)
}
