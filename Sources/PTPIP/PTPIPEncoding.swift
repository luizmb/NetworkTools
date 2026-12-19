// SPDX-License-Identifier: Apache-2.0

import Core
import Foundation
import FP

/// Why a packet or dataset can't be written.
public enum PTPIPEncodingError: Error, Sendable, Hashable {
    /// An operation request or response has more than five parameters, or an event more than three.
    case tooManyParameters(Int)
    /// A dataset string is longer than the 254 UTF-16 units its count byte allows.
    case stringTooLong(Int)
    /// A packet is longer than its 32-bit length field can say.
    case packetTooLong(Int)
}

/// An encoder of PTP/IP wire values.
public typealias PTPIPEncoder<A> = ByteEncoder<A, PTPIPEncodingError>

/// The encoders behind ``PTPIPCodec``. Everything is little-endian.
public enum PTPIPWriter {
    static let uint8: PTPIPEncoder<UInt8> = .byte
    static let uint16: PTPIPEncoder<UInt16> = .integer(.little)
    static let uint32: PTPIPEncoder<UInt32> = .integer(.little)
    static let uint64: PTPIPEncoder<UInt64> = .integer(.little)
    static let raw: PTPIPEncoder<[UInt8]> = .raw
    static let operationCode: PTPIPEncoder<PTPIPOperationCode> = uint16.contramap(\.rawValue)
    static let responseCode: PTPIPEncoder<PTPIPResponseCode> = uint16.contramap(\.rawValue)
    static let eventCode: PTPIPEncoder<PTPIPEventCode> = uint16.contramap(\.rawValue)
    static let objectFormat: PTPIPEncoder<PTPIPObjectFormat> = uint16.contramap(\.rawValue)
    static let dataPhase: PTPIPEncoder<PTPIPDataPhase> = uint32.contramap(\.rawValue)

    static func parameters(max: Int) -> PTPIPEncoder<[UInt32]> {
        ByteEncoders.many(uint32).guarded { $0.count > max ? .tooManyParameters($0.count) : nil }
    }

    /// 16 bytes, in RFC 4122 order.
    public static let guid: PTPIPEncoder<UUID> = raw.contramap(PTPIPCodec.bytes(of:))

    /// A NUL-terminated UTF-16LE string, as in the init packets.
    public static let terminatedString: PTPIPEncoder<String> = ByteEncoders.many(uint16).contramap { Array($0.utf16) + [0] }

    /// A PTP dataset string: a count of UTF-16 units including the NUL, then the units; empty is a single 0.
    public static let string = PTPIPEncoder<String> { text in
        let units = Array(text.utf16)
        return units.isEmpty ? .success([0])
            : units.count > 254 ? .failure(.stringTooLong(units.count))
            : ByteEncoders.many(uint16).run(units + [0]).map { [UInt8(units.count + 1)] + $0 }
    }

    /// A PTP array: a 32-bit count, then the elements.
    public static func array<A>(_ element: PTPIPEncoder<A>) -> PTPIPEncoder<[A]> {
        uint32.contramap { UInt32(truncatingIfNeeded: $0.count) } <> ByteEncoders.many(element)
    }

    static let identity: PTPIPEncoder<PTPIPIdentity> = guid.contramap(\.guid) <> terminatedString.contramap(\.name)

    static let request: PTPIPEncoder<PTPIPOperationRequest> = dataPhase.contramap(\.dataPhase)
        <> operationCode.contramap(\.code)
        <> uint32.contramap(\.transactionID)
        <> parameters(max: 5).contramap(\.parameters)

    static let response: PTPIPEncoder<PTPIPOperationResponse> = responseCode.contramap(\.code)
        <> uint32.contramap(\.transactionID)
        <> parameters(max: 5).contramap(\.parameters)

    static let event: PTPIPEncoder<PTPIPEvent> = eventCode.contramap(\.code)
        <> uint32.contramap(\.transactionID)
        <> parameters(max: 3).contramap(\.parameters)

    static let transaction: PTPIPEncoder<(UInt32, [UInt8])> = uint32.contramap(\.0) <> raw.contramap(\.1)

    /// A packet's payload, without the length and type.
    static let payload = PTPIPEncoder<PTPIPPacket> { packet in
        switch packet {
        case let .initCommandRequest(identity, version): (PTPIPWriter.identity <> uint32.contramap { _ in version }).run(identity)
        case let .initCommandAck(number, identity, version):
            (uint32.contramap { _ in number } <> PTPIPWriter.identity <> uint32.contramap { _ in version }).run(identity)
        case let .initEventRequest(number): uint32.run(number)
        case .initEventAck,
             .probeRequest,
             .probeResponse: .success([])
        case let .initFail(reason): uint32.run(reason)
        case let .operationRequest(request): PTPIPWriter.request.run(request)
        case let .operationResponse(response): PTPIPWriter.response.run(response)
        case let .event(event): PTPIPWriter.event.run(event)
        case let .startData(id, length): (uint32.contramap(\.0) <> uint64.contramap(\.1)).run((id, length))
        case let .data(id, payload),
             let .endData(id, payload): transaction.run((id, payload))
        case let .cancel(id): uint32.run(id)
        case let .other(_, payload): .success(payload)
        }
    }

    /// A whole packet: the payload first, so the header can carry the length.
    public static let packet = PTPIPEncoder<PTPIPPacket> { packet in
        payload.run(packet).flatMap { body in
            let length = 8 + body.count
            return length > Int(UInt32.max)
                ? .failure(.packetTooLong(length))
                : (uint32.contramap { _ in UInt32(length) } <> uint32.contramap(\.rawValue)).run(packet.type).map { $0 + body }
        }
    }

    static let vendor: PTPIPEncoder<DeviceVendor> = uint16.contramap(\.standardVersion)
        <> uint32.contramap(\.vendorExtensionID)
        <> uint16.contramap(\.vendorExtensionVersion)
        <> string.contramap(\.vendorExtensionDescription)
        <> uint16.contramap(\.functionalMode)

    static let capabilities: PTPIPEncoder<DeviceCapabilities> = array(operationCode).contramap(\.operationsSupported)
        <> array(eventCode).contramap(\.eventsSupported)
        <> array(uint16).contramap(\.devicePropertiesSupported)
        <> array(objectFormat).contramap(\.captureFormats)
        <> array(objectFormat).contramap(\.imageFormats)

    static let product: PTPIPEncoder<DeviceProduct> = string.contramap(\.manufacturer)
        <> string.contramap(\.model)
        <> string.contramap(\.deviceVersion)
        <> string.contramap(\.serialNumber)

    /// The `GetDeviceInfo` dataset.
    public static let deviceInfo: PTPIPEncoder<PTPIPDeviceInfo> =
        (vendor.contramap(\.vendor) <> capabilities.contramap(\.capabilities) <> product.contramap(\.product))
        .contramap(PTPIPCodec.deviceInfoParts.reverseGet)

    static let objectFile: PTPIPEncoder<ObjectFile> = uint32.contramap(\.storageID)
        <> objectFormat.contramap(\.objectFormat)
        <> uint16.contramap(\.protectionStatus)
        <> uint32.contramap(\.objectCompressedSize)

    static let objectPixels: PTPIPEncoder<ObjectPixels> = objectFormat.contramap(\.thumbFormat)
        <> uint32.contramap(\.thumbCompressedSize)
        <> uint32.contramap(\.thumbPixWidth)
        <> uint32.contramap(\.thumbPixHeight)
        <> uint32.contramap(\.imagePixWidth)
        <> uint32.contramap(\.imagePixHeight)
        <> uint32.contramap(\.imageBitDepth)

    static let objectTree: PTPIPEncoder<ObjectTree> = uint32.contramap(\.parentObject)
        <> uint16.contramap(\.associationType)
        <> uint32.contramap(\.associationDescription)
        <> uint32.contramap(\.sequenceNumber)

    static let objectNames: PTPIPEncoder<ObjectNames> = string.contramap(\.filename)
        <> string.contramap(\.captureDate)
        <> string.contramap(\.modificationDate)
        <> string.contramap(\.keywords)

    /// The `GetObjectInfo` dataset.
    public static let objectInfo: PTPIPEncoder<PTPIPObjectInfo> =
        (objectFile.contramap(\.file) <> objectPixels.contramap(\.pixels) <> objectTree.contramap(\.tree) <> objectNames.contramap(\.names))
        .contramap(PTPIPCodec.objectInfoParts.reverseGet)
}

extension Convert where Output == [UInt8] {
    /// Fails with the check's error before encoding, when it has one.
    func guarded(_ check: @escaping @Sendable (Input) -> Failure?) -> Convert {
        Convert { input in check(input).map(Result.failure) ?? run(input) }
    }
}
