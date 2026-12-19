// SPDX-License-Identifier: Apache-2.0

import Core
import Foundation
import FP

/// PTP/IP's wire format as values: packets, the two datasets cameras send most, and the framing of a
/// TCP byte stream into packets. The models stay plain data; everything that reads or writes bytes is here.
public enum PTPIPCodec {
    /// One whole packet.
    public static let decoder = Convert<[UInt8], PTPIPPacket, PTPIPDecodingError> { bytes in
        PTPIPWire.packet.parseAll(bytes[...], errors: PTPIPWire.errors)
    }

    /// One whole packet.
    public static let encoder: PTPIPEncoder<PTPIPPacket> = PTPIPWriter.packet

    /// The `GetDeviceInfo` dataset, from an operation's data phase.
    public static let deviceInfoDecoder = Convert<[UInt8], PTPIPDeviceInfo, PTPIPDecodingError> { bytes in
        PTPIPWire.deviceInfo.parse(bytes[...]).map(\.value)
    }

    /// The `GetDeviceInfo` dataset.
    public static let deviceInfoEncoder: PTPIPEncoder<PTPIPDeviceInfo> = PTPIPWriter.deviceInfo

    /// The `GetObjectInfo` dataset, from an operation's data phase.
    public static let objectInfoDecoder = Convert<[UInt8], PTPIPObjectInfo, PTPIPDecodingError> { bytes in
        PTPIPWire.objectInfo.parse(bytes[...]).map(\.value)
    }

    /// The `GetObjectInfo` dataset.
    public static let objectInfoEncoder: PTPIPEncoder<PTPIPObjectInfo> = PTPIPWriter.objectInfo

    /// A PTP array of 32-bit values, such as the data phase of `GetStorageIDs` or `GetObjectHandles`.
    public static let uint32ArrayDecoder = Convert<[UInt8], [UInt32], PTPIPDecodingError> { bytes in
        PTPIPWire.array(PTPIPWire.uint32).parse(bytes[...]).map(\.value)
    }

    /// A PTP array of 32-bit values.
    public static let uint32ArrayEncoder: PTPIPEncoder<[UInt32]> = PTPIPWriter.array(PTPIPWriter.uint32)

    /// Splits a TCP byte stream into packets. The state is the bytes of a packet still incomplete; feed
    /// each received chunk, get back every packet it completes.
    /// - Parameter bytes: The bytes just received.
    /// - Returns: The completed packets, or why the stream isn't PTP/IP.
    public static func frames(_ bytes: [UInt8]) -> Stateful<[UInt8], Result<[PTPIPPacket], PTPIPDecodingError>> {
        Stateful { buffer in
            buffer += bytes
            var packets: [PTPIPPacket] = []
            while buffer.count >= 4 {
                let length = buffer.prefix(4).reversed().reduce(UInt32(0)) { $0 << 8 | UInt32($1) }
                guard length >= 8 else { return .failure(.invalidLength(length)) }
                guard buffer.count >= Int(length) else { break }
                switch decoder.run(Array(buffer.prefix(Int(length)))) {
                case let .success(packet): packets.append(packet)
                case let .failure(error): return .failure(error)
                }
                buffer.removeFirst(Int(length))
            }
            return .success(packets)
        }
    }

    /// A GUID's 16 bytes, in RFC 4122 order.
    public static func bytes(of uuid: UUID) -> [UInt8] {
        withUnsafeBytes(of: uuid.uuid) { Array($0) }
    }

    /// The GUID in 16 bytes; shorter input is padded with zeros, longer is cut.
    public static func uuid(_ bytes: [UInt8]) -> UUID {
        let padded = Array((bytes + [UInt8](repeating: 0, count: 16)).prefix(16))
        return UUID(uuid: padded.withUnsafeBytes { $0.loadUnaligned(as: uuid_t.self) })
    }

    static let deviceInfoParts: Iso<DeviceInfoParts, PTPIPDeviceInfo> = CoreFP.iso(
        get: { parts in
            PTPIPDeviceInfo(
                standardVersion: parts.vendor.standardVersion,
                vendorExtensionID: parts.vendor.vendorExtensionID,
                vendorExtensionVersion: parts.vendor.vendorExtensionVersion,
                vendorExtensionDescription: parts.vendor.vendorExtensionDescription,
                functionalMode: parts.vendor.functionalMode,
                operationsSupported: parts.capabilities.operationsSupported,
                eventsSupported: parts.capabilities.eventsSupported,
                devicePropertiesSupported: parts.capabilities.devicePropertiesSupported,
                captureFormats: parts.capabilities.captureFormats,
                imageFormats: parts.capabilities.imageFormats,
                manufacturer: parts.product.manufacturer,
                model: parts.product.model,
                deviceVersion: parts.product.deviceVersion,
                serialNumber: parts.product.serialNumber
            )
        },
        reverseGet: { info in
            DeviceInfoParts(
                vendor: DeviceVendor(
                    standardVersion: info.standardVersion,
                    vendorExtensionID: info.vendorExtensionID,
                    vendorExtensionVersion: info.vendorExtensionVersion,
                    vendorExtensionDescription: info.vendorExtensionDescription,
                    functionalMode: info.functionalMode
                ),
                capabilities: DeviceCapabilities(
                    operationsSupported: info.operationsSupported,
                    eventsSupported: info.eventsSupported,
                    devicePropertiesSupported: info.devicePropertiesSupported,
                    captureFormats: info.captureFormats,
                    imageFormats: info.imageFormats
                ),
                product: DeviceProduct(
                    manufacturer: info.manufacturer,
                    model: info.model,
                    deviceVersion: info.deviceVersion,
                    serialNumber: info.serialNumber
                )
            )
        }
    )

    static let objectInfoParts: Iso<ObjectInfoParts, PTPIPObjectInfo> = CoreFP.iso(
        get: { parts in
            PTPIPObjectInfo(
                storageID: parts.file.storageID,
                objectFormat: parts.file.objectFormat,
                protectionStatus: parts.file.protectionStatus,
                objectCompressedSize: parts.file.objectCompressedSize,
                thumbFormat: parts.pixels.thumbFormat,
                thumbCompressedSize: parts.pixels.thumbCompressedSize,
                thumbPixWidth: parts.pixels.thumbPixWidth,
                thumbPixHeight: parts.pixels.thumbPixHeight,
                imagePixWidth: parts.pixels.imagePixWidth,
                imagePixHeight: parts.pixels.imagePixHeight,
                imageBitDepth: parts.pixels.imageBitDepth,
                parentObject: parts.tree.parentObject,
                associationType: parts.tree.associationType,
                associationDescription: parts.tree.associationDescription,
                sequenceNumber: parts.tree.sequenceNumber,
                filename: parts.names.filename,
                captureDate: parts.names.captureDate,
                modificationDate: parts.names.modificationDate,
                keywords: parts.names.keywords
            )
        },
        reverseGet: { info in
            ObjectInfoParts(
                file: ObjectFile(
                    storageID: info.storageID,
                    objectFormat: info.objectFormat,
                    protectionStatus: info.protectionStatus,
                    objectCompressedSize: info.objectCompressedSize
                ),
                pixels: ObjectPixels(
                    thumbFormat: info.thumbFormat,
                    thumbCompressedSize: info.thumbCompressedSize,
                    thumbPixWidth: info.thumbPixWidth,
                    thumbPixHeight: info.thumbPixHeight,
                    imagePixWidth: info.imagePixWidth,
                    imagePixHeight: info.imagePixHeight,
                    imageBitDepth: info.imageBitDepth
                ),
                tree: ObjectTree(
                    parentObject: info.parentObject,
                    associationType: info.associationType,
                    associationDescription: info.associationDescription,
                    sequenceNumber: info.sequenceNumber
                ),
                names: ObjectNames(
                    filename: info.filename,
                    captureDate: info.captureDate,
                    modificationDate: info.modificationDate,
                    keywords: info.keywords
                )
            )
        }
    )
}

// The datasets have more fields than the general `curry` takes (7), so the codec reads and writes them
// in groups, joined to the public model by the Isos above.

struct DeviceVendor: Sendable {
    let standardVersion: UInt16
    let vendorExtensionID: UInt32
    let vendorExtensionVersion: UInt16
    let vendorExtensionDescription: String
    let functionalMode: UInt16
}

struct DeviceCapabilities: Sendable {
    let operationsSupported: [PTPIPOperationCode]
    let eventsSupported: [PTPIPEventCode]
    let devicePropertiesSupported: [UInt16]
    let captureFormats: [PTPIPObjectFormat]
    let imageFormats: [PTPIPObjectFormat]
}

struct DeviceProduct: Sendable {
    let manufacturer: String
    let model: String
    let deviceVersion: String
    let serialNumber: String
}

struct DeviceInfoParts: Sendable {
    let vendor: DeviceVendor
    let capabilities: DeviceCapabilities
    let product: DeviceProduct
}

struct ObjectFile: Sendable {
    let storageID: UInt32
    let objectFormat: PTPIPObjectFormat
    let protectionStatus: UInt16
    let objectCompressedSize: UInt32
}

struct ObjectPixels: Sendable {
    let thumbFormat: PTPIPObjectFormat
    let thumbCompressedSize: UInt32
    let thumbPixWidth: UInt32
    let thumbPixHeight: UInt32
    let imagePixWidth: UInt32
    let imagePixHeight: UInt32
    let imageBitDepth: UInt32
}

struct ObjectTree: Sendable {
    let parentObject: UInt32
    let associationType: UInt16
    let associationDescription: UInt32
    let sequenceNumber: UInt32
}

struct ObjectNames: Sendable {
    let filename: String
    let captureDate: String
    let modificationDate: String
    let keywords: String
}

struct ObjectInfoParts: Sendable {
    let file: ObjectFile
    let pixels: ObjectPixels
    let tree: ObjectTree
    let names: ObjectNames
}
