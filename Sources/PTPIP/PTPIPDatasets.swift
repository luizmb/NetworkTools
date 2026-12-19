// SPDX-License-Identifier: Apache-2.0

import FP
import FPMacros

/// What a device is and can do: the `GetDeviceInfo` dataset (ISO 15740 §5.5.1).
@Lenses(init: .public)
public struct PTPIPDeviceInfo: Sendable, Hashable {
    public var standardVersion: UInt16
    public var vendorExtensionID: UInt32
    public var vendorExtensionVersion: UInt16
    public var vendorExtensionDescription: String
    public var functionalMode: UInt16
    public var operationsSupported: [PTPIPOperationCode]
    public var eventsSupported: [PTPIPEventCode]
    public var devicePropertiesSupported: [UInt16]
    public var captureFormats: [PTPIPObjectFormat]
    public var imageFormats: [PTPIPObjectFormat]
    public var manufacturer: String
    public var model: String
    public var deviceVersion: String
    public var serialNumber: String
}

/// What an object (a file or folder) is: the `GetObjectInfo` dataset (ISO 15740 §5.5.2).
@Lenses(init: .public)
public struct PTPIPObjectInfo: Sendable, Hashable {
    public var storageID: UInt32
    public var objectFormat: PTPIPObjectFormat
    public var protectionStatus: UInt16
    public var objectCompressedSize: UInt32
    public var thumbFormat: PTPIPObjectFormat
    public var thumbCompressedSize: UInt32
    public var thumbPixWidth: UInt32
    public var thumbPixHeight: UInt32
    public var imagePixWidth: UInt32
    public var imagePixHeight: UInt32
    public var imageBitDepth: UInt32
    public var parentObject: UInt32
    public var associationType: UInt16
    public var associationDescription: UInt32
    public var sequenceNumber: UInt32
    public var filename: String
    /// `YYYYMMDDThhmmss`, as the camera writes it.
    public var captureDate: String
    public var modificationDate: String
    public var keywords: String
}
